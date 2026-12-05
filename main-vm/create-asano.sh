#!/usr/bin/env bash
# Run as azureadmin on minos, without sudo. Passwords are prompted by IPA.
set -Eeuo pipefail
set +x
umask 022
export LC_ALL=C.UTF-8

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: bash create-asano.sh create|check
  create  Authenticate as admin, create asano, then verify asano's password.
  check   Authenticate as asano and verify Kerberos and OS user lookup.
Run on minos without sudo. No arguments or --help only display this help.
EOF
}

if [[ $# -eq 0 || "$1" == --help || "$1" == -h ]]; then
    usage
    exit 0
fi
[[ $# -eq 1 ]] || { usage >&2; exit 2; }
case "$1" in create|check) ;; *) usage >&2; exit 2 ;; esac
for program in hostname ipa kinit klist id getent; do
    command -v "$program" >/dev/null || die "Missing command: $program"
done
[[ "$(hostname -f)" == minos.lab.test ]] || die 'Run this script on minos.lab.test.'
[[ -t 0 && -t 1 ]] || die 'Use an interactive SSH terminal for password prompts.'
if getent -s files passwd asano >/dev/null; then
    die 'A local OS account named asano already exists. Resolve the name collision first.'
fi

if [[ "$1" == create ]]; then
    printf '\n1. Authenticate using the IPA admin password.\n'
    kinit admin@LAB.TEST
    printf '\n2. Set the initial password for asano (entered twice).\n'
    ipa user-add asano \
        --first=Hiroyoshi \
        --last=Asano \
        --homedir=/home/asano \
        --shell=/bin/bash \
        --password
    # Existing users cause user-add to fail; never reset their passwords here.
fi

printf '\n3. Authenticate as asano using the initial/current password.\n'
printf 'If prompted to change an expired password, choose the regular password now.\n'
kinit asano@LAB.TEST
klist
id asano
printf '\nKerberos authentication and OS user lookup for asano passed.\n'
printf 'Home directory creation and SSH public-key setup are separate steps.\n'
