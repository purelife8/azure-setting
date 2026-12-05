#!/usr/bin/env bash
# Configure minos to require password renewal even after SSH public-key auth.
set -Eeuo pipefail
set +x
umask 077
export LC_ALL=C.UTF-8

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
if [[ $# -eq 0 || "$1" == --help || "$1" == -h ]]; then
    printf 'Usage: sudo bash configure-ssh-onboarding.sh apply\n'
    printf 'Keep the existing azureadmin SSH session open while applying and testing.\n'
    exit 0
fi
[[ $# -eq 1 && "$1" == apply ]] || die 'Expected the single argument: apply'
[[ $EUID -eq 0 ]] || die 'Run with sudo bash.'
# shellcheck source=/dev/null
source /etc/os-release
[[ "$ID" == rhel && "$VERSION_ID" == 8.10 ]] || die 'RHEL 8.10 is required.'
[[ "$(hostname -f)" == minos.lab.test ]] || die 'Run on minos.lab.test.'
[[ -f /etc/ipa/default.conf ]] || die 'Install IPA first.'
[[ -x /usr/libexec/platform-python ]] || die 'platform-python is required.'
IFS=. read -r major minor _ <<< "$(sssd --version)"
[[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] || die 'Cannot parse SSSD version.'
(( major > 2 || (major == 2 && minor >= 9) )) ||
    die 'SSSD 2.9 or later is required for ipa_access_order.'

dnf -y install sssd-tools oddjob-mkhomedir
sssctl config-check
authselect check
# Do not replace a customized authentication profile automatically.
read -r profile _ <<< "$(authselect current --raw)"
[[ "$profile" == sssd ]] || die 'Expected the authselect sssd profile; inspect custom profiles manually.'
/usr/sbin/sshd -t

snippet=/etc/sssd/conf.d/99-minos-onboarding.conf
install -d -m 0700 /var/backups/minos-ssh-onboarding
backup=$(mktemp -d /var/backups/minos-ssh-onboarding/run.XXXXXXXX)
cp -a /etc/ssh/sshd_config "$backup/sshd_config"
had_snippet=0
if [[ -f "$snippet" ]]; then
    cp -a "$snippet" "$backup/sssd-snippet"
    had_snippet=1
fi
rollback_needed=1
rollback() {
    local status=$?
    trap - ERR
    set +e
    if [[ "$rollback_needed" == 1 ]]; then
        cp -a "$backup/sshd_config" /etc/ssh/sshd_config
        if [[ "$had_snippet" == 1 ]]; then
            cp -a "$backup/sssd-snippet" "$snippet"
        else
            rm -f "$snippet"
        fi
        systemctl restart sssd
        /usr/sbin/sshd -t && systemctl reload sshd
        printf 'SSH/SSSD files restored from %s. Review the error before retrying.\n' "$backup" >&2
    fi
    exit "$status"
}
trap rollback ERR

/usr/libexec/platform-python - /etc/sssd /etc/ssh/sshd_config "$snippet" <<'PY'
import configparser
import pathlib
import re
import sys

sssd_dir, sshd_path, snippet_path = map(pathlib.Path, sys.argv[1:])
config = configparser.ConfigParser(interpolation=None, strict=False)
paths = [sssd_dir / "sssd.conf"] + sorted((sssd_dir / "conf.d").glob("*.conf"))
config.read([str(path) for path in paths])
section = "domain/lab.test"
if not config.has_section(section):
    raise SystemExit("Expected [domain/lab.test] in the SSSD configuration.")
if config.get(section, "access_provider", fallback="").strip() != "ipa":
    raise SystemExit("Keep access_provider=ipa; do not replace HBAC with LDAP access rules.")

text = sshd_path.read_text()
begin = "# BEGIN MINOS IPA ONBOARDING"
end = "# END MINOS IPA ONBOARDING"
if text.count(begin) != text.count(end) or text.count(begin) > 1:
    raise SystemExit("Malformed managed SSH block; inspect it manually.")
text = re.sub(r"(?ms)^# BEGIN MINOS IPA ONBOARDING\n.*?^# END MINOS IPA ONBOARDING\n?", "", text)
block = """# BEGIN MINOS IPA ONBOARDING
PubkeyAuthentication yes
AuthenticationMethods publickey
PasswordAuthentication no
ChallengeResponseAuthentication no
UsePAM yes
AuthorizedKeysCommand /usr/bin/sss_ssh_authorizedkeys %u
AuthorizedKeysCommandUser nobody
# END MINOS IPA ONBOARDING
"""
sshd_path.write_text(block + text.lstrip("\n"))
snippet_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
snippet_path.write_text("""# Password expiry is evaluated even for SSH public-key logins.
[domain/lab.test]
ipa_access_order = expire,pwd_expire_policy_renew
ldap_pwd_policy = mit_kerberos
""")
snippet_path.chmod(0o600)
PY

sssctl config-check
/usr/sbin/sshd -t
# Confirm effective settings instead of assuming first-value precedence.
client_address=127.0.0.1
if [[ -n "${SSH_CONNECTION:-}" ]]; then
    read -r client_address _ <<< "$SSH_CONNECTION"
fi
for user in azureadmin asano; do
    effective=$(/usr/sbin/sshd -T -C "user=$user,host=minos.lab.test,addr=$client_address")
    for required in 'pubkeyauthentication yes' 'authenticationmethods publickey' \
        'passwordauthentication no' 'usepam yes' \
        'authorizedkeyscommand /usr/bin/sss_ssh_authorizedkeys %u' \
        'authorizedkeyscommanduser nobody'; do
        printf '%s\n' "$effective" | grep -Fx "$required"
    done
done
authselect enable-feature with-mkhomedir -b
systemctl enable --now oddjobd
systemctl restart sssd
systemctl reload sshd
rollback_needed=0
trap - ERR
printf '\nConfiguration applied. Backup: %s\n' "$backup"
printf 'Keep this session open. First verify a NEW azureadmin SSH connection.\n'
printf 'Then test asano with ssh -t: key proof -> initial password -> new password.\n'
printf 'Successful configuration checks do not prove that the first-login flow works.\n'
