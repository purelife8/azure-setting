#!/usr/bin/env bash
# Administrator-side onboarding. Never authenticate as the new user here.
set -Eeuo pipefail
set +x
umask 022
export LC_ALL=C.UTF-8

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: bash create-asano.sh create PUBLIC_KEY.pub
       bash create-asano.sh add-key PUBLIC_KEY.pub
       bash create-asano.sh check
  create   Register the supplied public key and set an initial password.
  add-key  Add a key to an existing account without replacing existing keys.
  check    Show IPA attributes and OS user lookup; no asano password is used.
Run as the administrator on minos, without sudo.
Notify the user of the initial password after creation.
The user must change it during their own first interactive SSH login.
EOF
}

if [[ $# -eq 0 || "$1" == --help || "$1" == -h ]]; then usage; exit 0; fi
action=$1
case "$action" in
    create|add-key) [[ $# -eq 2 ]] || { usage >&2; exit 2; } ;;
    check) [[ $# -eq 1 ]] || { usage >&2; exit 2; } ;;
    *) usage >&2; exit 2 ;;
esac
for program in hostname ipa kinit id getent ssh-keygen; do
    command -v "$program" >/dev/null || die "Missing command: $program"
done
[[ "$(hostname -f)" == minos.lab.test ]] || die 'Run on minos.lab.test.'
[[ -t 0 && -t 1 ]] || die 'Use an interactive administrator SSH terminal.'
if getent -s files passwd asano >/dev/null; then
    die 'A local account named asano already exists. Resolve the name collision first.'
fi

if [[ "$action" != check ]]; then
    [[ -f "$2" && -r "$2" ]] || die 'The public-key file is not readable.'
    public_key=$(awk 'NF {sub(/\r$/, ""); print}' "$2")
    [[ -n "$public_key" && "$public_key" != *$'\n'* ]] ||
        die 'Provide exactly one OpenSSH public key.'
    read -r key_type _ <<< "$public_key"
    case "$key_type" in
        ssh-rsa|ssh-ed25519|ecdsa-sha2-*|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
        *) die 'Expected a public key, not a private key or authorized_keys options.' ;;
    esac
    printf 'Public-key fingerprint:\n'
    ssh-keygen -l -f "$2" || die 'Invalid public key.'
fi

printf '\nAuthenticate using the IPA admin password.\n'
kinit admin@LAB.TEST
case "$action" in
    create)
        printf '\nSet the initial password for asano (entered twice).\n'
        ipa user-add asano \
            --first=Hiroyoshi \
            --last=Asano \
            --homedir=/home/asano \
            --shell=/bin/bash \
            --sshpubkey="$public_key" \
            --password
        ;;
    add-key)
        ipa user-mod asano --addattr="ipaSshPubKey=$public_key"
        ;;
esac
ipa user-show asano --all
id asano
printf '\nAdministrator-side checks completed. The first user login is still unverified.\n'
printf 'Notify asano of the login name, server, and initial password separately.\n'
printf 'Do not run kinit asano or complete the password change on the user behalf.\n'
printf 'The first login must use ssh -t with the corresponding private key.\n'
