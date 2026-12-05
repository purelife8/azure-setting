#!/usr/bin/env bash
# RHEL 8.10 / minos.lab.test / Azure PAYG
# Usage: sudo bash setup-minos.sh hostname|ipa|check
set -Eeuo pipefail
set +x
umask 022
# IPA Python tools require UTF-8 even when the calling shell uses C/ASCII.
export LC_ALL=C.UTF-8

readonly FQDN=minos.lab.test
readonly SHORT_NAME=minos
readonly DOMAIN=lab.test
readonly REALM=LAB.TEST
readonly PRIVATE_IP=172.16.0.4
readonly CLIENT_SUBNET=172.16.0.0/24
readonly DNS_FORWARDER=168.63.129.16

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
trap 'printf "ERROR: line %s failed; setup stopped.\n" "$LINENO" >&2' ERR

usage() {
    cat <<'EOF'
Usage: sudo bash setup-minos.sh hostname|ipa|check
  hostname  Back up and configure hostname, hosts, and cloud-init persistence.
  ipa       Install IdM + DNS interactively; requires the hostname stage.
  check     Check hostname, IdM services, time, and DNS after installation.
No arguments or --help: show this help without changing the system.
Run on minos itself, not Azure Cloud Shell.
EOF
}

preflight() {
    [[ $EUID -eq 0 ]] || die 'Run with sudo bash.'
    # shellcheck source=/dev/null
    source /etc/os-release
    [[ "$ID" == rhel && "$VERSION_ID" == 8.10 ]] ||
        die 'This script is for Red Hat Enterprise Linux 8.10 only.'
    [[ "$(uname -m)" == x86_64 ]] || die 'Expected x86_64.'
    ip -4 -o addr show | awk -v ip="$PRIVATE_IP" '
        {split($4, a, "/"); if (a[1] == ip) found=1}
        END {exit !found}
    ' || die "This machine does not have $PRIVATE_IP."
}

require_unconfigured_ipa() {
    [[ ! -e /etc/ipa/default.conf ]] ||
        die 'Existing IPA configuration found. Inspect it before proceeding; no automatic reinstall.'
}

# Preserve comments and unrelated hosts. Remove our two names from old
# addresses, merge aliases for PRIVATE_IP, and write one canonical entry.
render_hosts() {
    awk -v ip="$PRIVATE_IP" -v fqdn="$FQDN" -v short="$SHORT_NAME" '
    {
        original=$0
        text=$0
        comment=""
        pos=index(text, "#")
        if (pos) {
            comment=substr(text, pos)
            text=substr(text, 1, pos-1)
        }
        gsub(/^[ \t]+|[ \t]+$/, "", text)
        count=split(text, field, /[ \t]+/)
        if (count < 2) { print original; next }
        aliases=""
        changed=0
        for (i=2; i<=count; i++) {
            name=field[i]
            if (tolower(name) == fqdn || tolower(name) == short) { changed=1; continue }
            if (field[1] == ip) {
                if (!seen[name]++) extra=extra " " name
            } else {
                aliases=aliases " " name
            }
        }
        if (field[1] == ip) {
            if (comment != "") print comment
        } else if (!changed) {
            print original
        } else if (aliases != "") {
            print field[1] aliases (comment == "" ? "" : " " comment)
        } else if (comment != "") {
            print comment
        }
    }
    END { print ip " " fqdn " " short extra }
    '
}

check_hostname() {
    [[ "$(hostnamectl --static)" == "$FQDN" ]] || die 'Run the hostname stage first.'
    [[ "$(hostname -f)" == "$FQDN" ]] || die 'hostname -f does not match the configured FQDN.'
    getent ahostsv4 "$FQDN" | awk -v ip="$PRIVATE_IP" '
        {found=1; if ($1 != ip) bad=1}
        END {exit (!found || bad)}
    ' || die 'The hostname must resolve only to the configured private IPv4 address.'
    hostnamectl --static
    getent hosts "$FQDN"
}

configure_hostname() {
    require_unconfigured_ipa
    local backup
    backup="/var/backups/minos-setup/$(date -u +%Y%m%dT%H%M%S.%N)"
    install -d -m 0700 "$backup"
    cp -a /etc/hosts "$backup/hosts"
    if [[ -e /etc/hostname ]]; then
        cp -a /etc/hostname "$backup/hostname"
    fi
    render_hosts < /etc/hosts > "$backup/hosts.new"
    # Keep the original hosts inode, permissions, and SELinux context.
    cat "$backup/hosts.new" > /etc/hosts
    hostnamectl set-hostname "$FQDN"

    if [[ -d /etc/cloud/cloud.cfg.d ]]; then
        if [[ -e /etc/cloud/cloud.cfg.d/99-minos-hostname.cfg ]]; then
            cp -a /etc/cloud/cloud.cfg.d/99-minos-hostname.cfg "$backup/cloud-init.cfg"
        fi
        cat > /etc/cloud/cloud.cfg.d/99-minos-hostname.cfg <<'EOF'
# Managed by setup-minos.sh; keep the IdM hostname and hosts mapping.
preserve_hostname: true
manage_etc_hosts: false
EOF
        chmod 0644 /etc/cloud/cloud.cfg.d/99-minos-hostname.cfg
    fi
    printf 'Backup directory: %s\n' "$backup"
    check_hostname
}

configure_firewall() {
    local interface zone service rule
    # A fresh Azure image might not have firewalld running.
    # Retain access through the existing standard SSH port when enabling it.
    if ! systemctl is-active --quiet firewalld; then
        firewall-offline-cmd --add-service=ssh
        systemctl enable --now firewalld
    fi
    systemctl enable firewalld
    interface=$(ip -4 -o addr show | awk -v ip="$PRIVATE_IP" '
        {split($4, a, "/"); if (a[1] == ip) {print $2; exit}}
    ')
    zone=$(firewall-cmd --get-zone-of-interface="$interface" 2>/dev/null || true)
    if [[ -z "$zone" || "$zone" == "no zone" ]]; then
        zone=$(firewall-cmd --get-default-zone)
    fi
    for service in freeipa-4 dns; do
        rule="rule family=\"ipv4\" source address=\"$CLIENT_SUBNET\" service name=\"$service\" accept"
        firewall-cmd --zone="$zone" --add-rich-rule="$rule"
        firewall-cmd --permanent --zone="$zone" --add-rich-rule="$rule"
    done
    # No reload: preserve existing runtime rules and SSH sessions.
    printf 'IdM/DNS rules added to zone %s for source %s.\n' "$zone" "$CLIENT_SUBNET"
}

check_installation() {
    check_hostname
    [[ -e /etc/ipa/default.conf ]] || die 'IPA has not been configured.'
    ipactl status
    chronyc tracking
    chronyc waitsync 1 0.5 0 1 || die 'Time synchronization check failed.'
    dig +time=3 +tries=1 "@$PRIVATE_IP" "$FQDN" A +short |
        grep -Fxq "$PRIVATE_IP" || die 'The IPA DNS A record is missing.'
    dig +time=3 +tries=1 +tcp "@$PRIVATE_IP" "$FQDN" A +short |
        grep -Fxq "$PRIVATE_IP" || die 'The IPA DNS TCP query failed.'
    dig +time=3 +tries=1 "@$PRIVATE_IP" "_ldap._tcp.$DOMAIN" SRV +short |
        grep -Fq "$FQDN." || die 'The LDAP SRV record is missing.'
    [[ -n "$(dig +time=3 +tries=1 "@$PRIVATE_IP" www.redhat.com A +short)" ]] ||
        die 'External DNS forwarding failed.'
    printf '\nReverse DNS (inspect the result):\n'
    dig +time=3 +tries=1 "@$PRIVATE_IP" -x "$PRIVATE_IP" +short
    printf '\nLocal checks passed. Next: kinit admin, then ipa user-find.\n'
}

install_ipa() {
    require_unconfigured_ipa
    check_hostname
    [[ -t 0 && -t 1 ]] || die 'Use an interactive SSH terminal for the IPA password prompts.'
    [[ "$(getenforce)" != Disabled ]] || die 'Enable SELinux and reboot before installing IdM.'
    awk '/MemTotal:/ {exit ($2 < 3800000)}' /proc/meminfo ||
        die 'IdM requires at least approximately 4 GiB RAM.'

    dnf -y module enable idm:DL1
    dnf -y distro-sync
    dnf -y module install idm:DL1/dns
    dnf -y install chrony bind-utils firewalld
    systemctl enable --now chronyd
    chronyc waitsync 30 0.5 0 2 ||
        die 'Time is not synchronized. Inspect chronyc sources -v before retrying.'
    [[ -n "$(dig +time=3 +tries=1 "@$DNS_FORWARDER" www.redhat.com A +short)" ]] ||
        die 'Azure DNS is unreachable. Check DNS connectivity before installing IPA.'

    printf '\nEnter Directory Manager and IPA admin passwords in the installer.\n'
    printf 'Do not put passwords in this script or in command-line arguments.\n\n'
    ipa-server-install \
        --hostname="$FQDN" \
        --domain="$DOMAIN" \
        --realm="$REALM" \
        --ip-address="$PRIVATE_IP" \
        --setup-dns \
        --forwarder="$DNS_FORWARDER" \
        --auto-reverse \
        --no-dnssec-validation \
        --no-ntp
    configure_firewall
    check_installation
    printf '\nVNet DNS is unchanged. Validate from another VM before switching clients to %s.\n' "$PRIVATE_IP"
}

if [[ $# -eq 0 || "$1" == --help || "$1" == -h ]]; then
    usage
    exit 0
fi
[[ $# -eq 1 ]] || { usage >&2; exit 2; }
case "$1" in
    hostname|ipa|check) ;;
    *) usage >&2; exit 2 ;;
esac
preflight
case "$1" in
    hostname) configure_hostname ;;
    ipa) install_ipa ;;
    check) check_installation ;;
esac
