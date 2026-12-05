#!/usr/bin/env bash
# Create an IPA sudo rule for asano on minos only. Run without sudo.
set -Eeuo pipefail
set +x
umask 022
export LC_ALL=C.UTF-8
readonly RULE=minos-asano-admin

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: bash configure-asano-sudo.sh apply|check|refresh
  apply  Create a NEW IPA rule: asano, minos only, all commands, password required.
  check  Display the existing rule without changing it.
  refresh  Refresh the local SSSD sudo cache without recreating the rule.
Run in the administrator's SSH session on minos, without sudo.
apply/check require IPA admin credentials; refresh uses OS sudo privileges.
Existing rules are not overwritten.
EOF
}
if [[ $# -eq 0 || "$1" == --help || "$1" == -h ]]; then usage; exit 0; fi
[[ $# -eq 1 ]] || { usage >&2; exit 2; }
case "$1" in apply|check|refresh) ;; *) usage >&2; exit 2 ;; esac
for program in hostname ipa kinit sudo; do
    command -v "$program" >/dev/null || die "Missing command: $program"
done
[[ "$(hostname -f)" == minos.lab.test ]] || die 'Run on minos.lab.test.'
[[ -t 0 && -t 1 ]] || die 'Use an interactive administrator SSH terminal.'
refresh_rules() {
    sudo sss_cache -R -d lab.test
    sudo systemctl restart sssd
    sudo -l -U asano
}
if [[ "$1" == refresh ]]; then
    refresh_rules
    exit 0
fi
kinit admin@LAB.TEST
ipa user-show asano
ipa host-show minos.lab.test

if [[ "$1" == apply ]]; then
    # A duplicate rule makes this command fail without altering that rule.
    ipa sudorule-add "$RULE" \
        --desc='Password-authenticated sudo for asano on minos only' \
        --cmdcat=all --runasusercat=all --runasgroupcat=all
    # Configure the option and host before adding the user last.
    ipa sudorule-add-option "$RULE" --sudooption='authenticate'
    ipa sudorule-add-host "$RULE" --hosts=minos.lab.test
    ipa sudorule-add-user "$RULE" --users=asano
fi
ipa sudorule-show "$RULE" --all
if [[ "$1" == apply ]]; then
    refresh_rules
fi
printf '\nIPA rule check completed. Verify sudo authentication in the asano session.\n'
printf 'In the asano SSH session, run: sudo -k; sudo whoami\n'
printf 'Enter the IPA password for asano; expected result: root.\n'
