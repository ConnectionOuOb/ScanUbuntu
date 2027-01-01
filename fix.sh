#!/usr/bin/env bash
# Local defensive hardening helper. Applies only named Ubuntu controls.

set -u
set -o pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    cat <<'EOF'
Usage: sudo ./fix.sh <component> [component ...]

Components:
  ufw unattended-upgrades ssh fail2ban apparmor auditd
  rkhunter chkrootkit iproute2 ssh-log-monitoring
EOF
    exit 0
fi

if [[ "${EUID}" -ne 0 ]]; then
    echo "Please run this script with sudo or as root" >&2
    exit 1
fi

if [[ $# -eq 0 ]]; then
    echo "Usage: $0 <component> [component ...]" >&2
    exit 1
fi

APT_UPDATED=0
COMPLETED=()
FAILED=()
export DEBIAN_FRONTEND=noninteractive

backup_file() {
    local path="$1"
    if [[ -f "$path" ]]; then
        cp -a "$path" "${path}.scanubuntu.bak.$(date +%Y%m%d%H%M%S)"
    fi
}

apt_update_once() {
    if [[ "$APT_UPDATED" -eq 0 ]]; then
        apt-get update
        APT_UPDATED=1
    fi
}

install_package() {
    local package="$1"
    if dpkg -s "$package" >/dev/null 2>&1; then
        echo "$package already installed"
        return 0
    fi
    apt_update_once
    apt-get install -y "$package"
}

enable_service() {
    local service="$1"
    systemctl enable --now "$service"
}

ssh_service_name() {
    if systemctl list-unit-files --type=service --no-legend 2>/dev/null | grep -q '^sshd\.service'; then
        echo sshd
    else
        echo ssh
    fi
}

ssh_listen_port() {
    local port=22
    local detected=""
    if command -v sshd >/dev/null 2>&1; then
        detected=$(sshd -T 2>/dev/null | awk 'tolower($1)=="port" {print $2; exit}')
    fi
    if [[ "$detected" =~ ^[0-9]+$ ]]; then
        port=$detected
    fi
    printf '%s\n' "$port"
}

configure_ssh() {
    install_package openssh-server || return 1
    local drop_in="/etc/ssh/sshd_config.d/99-scanubuntu.conf"
    mkdir -p /etc/ssh/sshd_config.d
    backup_file "$drop_in"
    cat <<'CFG' > "$drop_in"
# Managed by ScanUbuntu. Review before relying on this in production.
PermitRootLogin prohibit-password
CFG
    if sshd -t; then
        enable_service "$(ssh_service_name)" || return 1
        systemctl reload "$(ssh_service_name)" || systemctl restart "$(ssh_service_name)" || return 1
    else
        echo "sshd configuration test failed; leaving previous SSH settings in place" >&2
        rm -f "$drop_in"
        return 1
    fi
    return 0
}

configure_component() {
    local component="$1"
    case "$component" in
        ufw)
            install_package ufw || return 1
            local ssh_port
            ssh_port=$(ssh_listen_port)
            ufw allow "${ssh_port}/tcp" || return 1
            ufw --force enable || return 1
            return 0
            ;;
        unattended-upgrades)
            install_package unattended-upgrades || return 1
            backup_file /etc/apt/apt.conf.d/20auto-upgrades
            cat <<'CFG' > /etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::AutocleanInterval "7";
APT::Periodic::Unattended-Upgrade "1";
CFG
            enable_service unattended-upgrades || true
            return 0
            ;;
        ssh)
            configure_ssh
            ;;
        fail2ban)
            install_package fail2ban || return 1
            enable_service fail2ban || return 1
            return 0
            ;;
        apparmor)
            install_package apparmor || return 1
            install_package apparmor-utils || true
            enable_service apparmor || return 1
            return 0
            ;;
        auditd)
            install_package auditd || return 1
            enable_service auditd || return 1
            return 0
            ;;
        rkhunter)
            install_package rkhunter || return 1
            return 0
            ;;
        chkrootkit)
            install_package chkrootkit || return 1
            return 0
            ;;
        iproute2)
            install_package iproute2 || return 1
            return 0
            ;;
        ssh-log-monitoring)
            install_package rsyslog || return 1
            enable_service rsyslog || return 1
            if [[ ! -f /var/log/auth.log ]]; then
                touch /var/log/auth.log
                chown syslog:adm /var/log/auth.log
                chmod 640 /var/log/auth.log
            fi
            return 0
            ;;
        *)
            echo "Unknown component: $component" >&2
            return 1
            ;;
    esac
}

for component in "$@"; do
    if [[ ! "$component" =~ ^[a-z0-9-]+$ ]]; then
        echo "Invalid component name: $component" >&2
        FAILED+=("$component")
        continue
    fi
    echo "Applying fixes for $component"
    if configure_component "$component"; then
        COMPLETED+=("$component")
    else
        FAILED+=("$component")
    fi
    echo
done

echo "Completed components:"
if [[ ${#COMPLETED[@]} -gt 0 ]]; then
    for item in "${COMPLETED[@]}"; do
        echo "  - $item"
    done
else
    echo "  (none)"
fi

echo
echo "Failed components:"
if [[ ${#FAILED[@]} -gt 0 ]]; then
    for item in "${FAILED[@]}"; do
        echo "  - $item"
    done
    exit 1
fi
echo "  (none)"
