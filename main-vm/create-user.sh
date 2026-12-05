#!/usr/bin/env bash
# Create a new IPA user, register a public key, and optionally grant sudo.
# Run as the administrator on minos, without sudo around this script.
set -Eeuo pipefail
set +x
umask 022
export LC_ALL=C.UTF-8

readonly HOST=minos.lab.test
readonly DOMAIN=lab.test
readonly REALM=LAB.TEST
login=''
first_name=''
last_name=''
key_file=''
sudo_choice=''
created_user=0

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: bash create-user.sh [options]
  --user LOGIN     New login: lowercase letter, then letters/digits/._- (max 32).
  --first NAME     First name.
  --last NAME      Last name.
  --key FILE.pub   One OpenSSH public key, never a private key.
  --sudo yes|no    Grant sudo on minos only; authentication is still required.
  -h, --help       Show help without changing anything.

Missing fields are prompted. The sudo prompt defaults to no.
Run in an interactive administrator SSH terminal on minos, without sudo.
The IPA admin and initial user passwords are entered only in IPA prompts.
The new user's first SSH login must change the initial password.
Existing users and same-name sudo rules are not overwritten.

Example:
  bash create-user.sh --user tanaka --first Taro --last Tanaka \
    --key /home/azureadmin/tanaka.pub --sudo yes
EOF
}
failed() {
    local status=$?
    trap - ERR
    printf 'ERROR: setup stopped for %s.\n' "$login" >&2
    if [[ "$created_user" == 1 ]]; then
        printf 'The IPA user already exists; do not run creation again or reset its password blindly.\n' >&2
        printf 'Inspect with: ipa user-show %s --all\n' "$login" >&2
        printf 'If sudo was requested, inspect: ipa sudorule-show minos-%s-admin --all\n' "$login" >&2
    fi
    exit "$status"
}
trap failed ERR

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --user|--first|--last|--key|--sudo)
            [[ $# -ge 2 ]] || die "Missing value for $1"
            case "$1" in
                --user) login=$2 ;;
                --first) first_name=$2 ;;
                --last) last_name=$2 ;;
                --key) key_file=$2 ;;
                --sudo) sudo_choice=$2 ;;
            esac
            shift 2
            ;;
        *) die "Unknown option: $1 (use --help)" ;;
    esac
done
for program in hostname ipa kinit id getent ssh-keygen awk; do
    command -v "$program" >/dev/null || die "Missing command: $program"
done
[[ "$(hostname -f)" == "$HOST" ]] || die "Run on $HOST."
[[ -t 0 && -t 1 ]] || die 'Use an interactive administrator SSH terminal.'

if [[ -z "$login" ]]; then IFS= read -r -p 'Login name: ' login; fi
if [[ -z "$first_name" ]]; then IFS= read -r -p 'First name: ' first_name; fi
if [[ -z "$last_name" ]]; then IFS= read -r -p 'Last name: ' last_name; fi
if [[ -z "$key_file" ]]; then IFS= read -r -p 'Public-key file: ' key_file; fi
if [[ -z "$sudo_choice" ]]; then
    IFS= read -r -p 'Grant sudo on minos? [yes/no] (default: no): ' sudo_choice
    sudo_choice=${sudo_choice:-no}
fi
sudo_choice=${sudo_choice,,}
[[ "$login" =~ ^[a-z][a-z0-9_.-]{0,31}$ ]] || die 'Invalid login name (see --help).'
[[ -n "$first_name" && -n "$last_name" ]] || die 'First and last names are required.'
case "$sudo_choice" in yes|no) ;; *) die 'The --sudo value must be yes or no.' ;; esac
if getent -s files passwd "$login" >/dev/null; then
    die "A local OS account named $login already exists."
fi
case "$key_file" in '~/'*) key_file="$HOME/${key_file:2}" ;; esac
[[ -f "$key_file" && -r "$key_file" ]] || die 'The public-key file is not readable.'
public_key=$(awk 'NF {sub(/\r$/, ""); print}' "$key_file")
[[ -n "$public_key" && "$public_key" != *$'\n'* ]] || die 'Provide exactly one OpenSSH public key.'
read -r key_type _ <<< "$public_key"
case "$key_type" in
    ssh-rsa|ssh-ed25519|ecdsa-sha2-*|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
    *) die 'Expected a public key, not a private key or authorized_keys options.' ;;
esac
printf 'Public-key fingerprint:\n'
ssh-keygen -l -f "$key_file" || die 'Invalid public key.'
if [[ "$sudo_choice" == yes ]]; then
    for program in sudo sss_cache systemctl; do
        command -v "$program" >/dev/null || die "Missing command: $program"
    done
    # Validate the administrator's OS sudo authentication before creating a user.
    sudo -v
fi

printf '\nUser: %s (%s %s); sudo on %s: %s\n' "$login" "$first_name" "$last_name" "$HOST" "$sudo_choice"
printf 'Authenticate using the IPA admin password.\n'
kinit "admin@$REALM"
if ipa user-show "$login" >/dev/null 2>&1; then
    die "IPA user $login already exists; it was not changed."
fi
rule="minos-$login-admin"
if [[ "$sudo_choice" == yes ]]; then
    ipa host-show "$HOST"
    if ipa sudorule-show "$rule" >/dev/null 2>&1; then
        die "Sudo rule $rule already exists; inspect it before creating this user."
    fi
fi

printf '\nSet the initial password for %s in the IPA prompts (entered twice).\n' "$login"
ipa user-add "$login" \
    --first="$first_name" \
    --last="$last_name" \
    --homedir="/home/$login" \
    --shell=/bin/bash \
    --sshpubkey="$public_key" \
    --password
created_user=1

if [[ "$sudo_choice" == yes ]]; then
    ipa sudorule-add "$rule" \
        --desc="Password-authenticated sudo for $login on minos only" \
        --cmdcat=all --runasusercat=all --runasgroupcat=all
    ipa sudorule-add-option "$rule" --sudooption='authenticate'
    ipa sudorule-add-host "$rule" --hosts="$HOST"
    ipa sudorule-add-user "$rule" --users="$login"
    ipa sudorule-show "$rule" --all
    sudo sss_cache -R -d "$DOMAIN"
    sudo systemctl restart sssd
    sudo -l -U "$login"
fi

ipa user-show "$login" --all
id "$login"
printf '\nAdministrator-side registration completed for %s (sudo: %s).\n' "$login" "$sudo_choice"
printf 'Notify the user of the login name, server, and initial password separately.\n'
printf 'Do not authenticate as the new user or change the initial password on their behalf.\n'
printf 'The user must first connect with ssh -t and the corresponding private key.\n'
if [[ "$sudo_choice" == yes ]]; then
    printf 'After first login/password change, verify in the user session: sudo -k; sudo whoami\n'
else
    printf 'No per-user sudo rule was created. Existing independent policies still apply.\n'
fi
