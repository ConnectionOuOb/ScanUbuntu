#!/usr/bin/env bash
# Local defensive audit for an Ubuntu host. Does not change system state.

set -u
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

ENABLED_LABELS=()
DISABLED_LABELS=()
DISABLED_KEYS=()
WARN_LABELS=()

usage() {
    cat <<'EOF'
Usage: ./scan.sh [--help]

Run a local read-only Ubuntu security posture check.
Some checks need root to read firewall, AppArmor, or auth logs.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

if [[ $# -gt 0 ]]; then
    echo "Unknown argument: $1" >&2
    usage >&2
    exit 2
fi

have_cmd() {
    command -v "$1" >/dev/null 2>&1
}

run_root() {
    if [[ "${EUID}" -eq 0 ]]; then
        "$@"
    elif have_cmd sudo && sudo -n true >/dev/null 2>&1; then
        sudo -n "$@"
    else
        return 127
    fi
}

mark_enabled() {
    ENABLED_LABELS+=("$1")
}

mark_disabled() {
    local key="$1"
    local label="$2"
    DISABLED_LABELS+=("$label")
    if [[ -n "$key" ]]; then
        DISABLED_KEYS+=("$key")
    fi
}

mark_warn() {
    WARN_LABELS+=("$1")
}

sshd_effective() {
    local key="$1"
    local value=""
    local key_lc
    key_lc=$(tr '[:upper:]' '[:lower:]' <<<"$key")
    if have_cmd sshd; then
        value=$(run_root sshd -T 2>/dev/null | awk -v k="$key_lc" 'tolower($1)==k {print $2; exit}')
    fi
    if [[ -z "$value" ]]; then
        local file
        for file in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
            [[ -f "$file" ]] || continue
            local line
            line=$(grep -Ei "^[[:space:]]*${key}[[:space:]]+" "$file" 2>/dev/null | tail -n 1 || true)
            if [[ -n "$line" ]]; then
                value=$(awk '{print $2}' <<<"$line")
            fi
        done
    fi
    printf '%s\n' "$value"
}

echo "=============================="
echo " Ubuntu Security Check Tool"
echo "=============================="
echo "Scope: this host only"
echo

check_ufw() {
    echo "1. UFW firewall"
    if have_cmd ufw; then
        local status
        if status=$(run_root ufw status 2>/dev/null | head -n 1); then
            if grep -q "Status: active" <<<"$status"; then
                mark_enabled "UFW Firewall"
                run_root ufw status verbose || true
            else
                mark_disabled "ufw" "UFW Firewall (inactive)"
                echo "Status: inactive"
            fi
        else
            mark_warn "UFW status requires root"
            echo "Need root to read UFW status"
        fi
    else
        mark_disabled "ufw" "UFW Firewall (not installed)"
        echo "UFW is not installed"
    fi
    echo
}

check_unattended_upgrades() {
    echo "2. Automatic security updates"
    if have_cmd apt-cache; then
        local installed
        installed=$(apt-cache policy unattended-upgrades 2>/dev/null | awk '/Installed:/ {print $2; exit}')
        if [[ -n "$installed" && "$installed" != "(none)" ]]; then
            echo "Installed: $installed"
            if [[ -f /etc/apt/apt.conf.d/20auto-upgrades ]] && grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades; then
                mark_enabled "Unattended-upgrades"
                cat /etc/apt/apt.conf.d/20auto-upgrades
            else
                mark_disabled "unattended-upgrades" "Unattended-upgrades (not configured)"
            fi
        else
            mark_disabled "unattended-upgrades" "Unattended-upgrades (not installed)"
            echo "Not installed"
        fi
    else
        mark_warn "apt-cache not available"
        echo "apt-cache is not available"
    fi
    echo
}

check_ssh() {
    echo "3. SSH configuration"
    if [[ -f /etc/ssh/sshd_config ]] || have_cmd sshd; then
        local permit_root password_auth
        permit_root=$(sshd_effective "PermitRootLogin")
        password_auth=$(sshd_effective "PasswordAuthentication")
        echo "PermitRootLogin: ${permit_root:-default/unknown}"
        echo "PasswordAuthentication: ${password_auth:-default/unknown}"

        if systemctl is-active --quiet ssh 2>/dev/null || systemctl is-active --quiet sshd 2>/dev/null; then
            mark_enabled "SSH Service"
        else
            mark_disabled "ssh" "SSH Service (inactive)"
        fi

        case "${permit_root,,}" in
            yes)
                mark_disabled "ssh" "SSH root login permitted"
                ;;
        esac
        case "${password_auth,,}" in
            yes)
                mark_warn "SSH password authentication is enabled"
                ;;
        esac
    else
        mark_disabled "ssh" "SSH Service (config not found)"
    fi
    echo
}

check_fail2ban() {
    echo "4. Fail2ban"
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
        mark_enabled "Fail2ban"
        systemctl status fail2ban --no-pager | grep Active || true
        run_root fail2ban-client status 2>/dev/null || true
    else
        mark_disabled "fail2ban" "Fail2ban (inactive or not installed)"
        echo "Status: inactive or not installed"
    fi
    echo
}

check_apparmor() {
    echo "5. AppArmor"
    if have_cmd aa-status; then
        if run_root aa-status >/dev/null 2>&1; then
            mark_enabled "AppArmor"
            run_root aa-status 2>/dev/null | head -n 20 || true
        else
            if [[ "${EUID}" -ne 0 ]] && ! (have_cmd sudo && sudo -n true >/dev/null 2>&1); then
                mark_warn "AppArmor status requires root"
                echo "Need root to read AppArmor status"
            else
                mark_disabled "apparmor" "AppArmor (not active)"
            fi
        fi
    else
        mark_disabled "apparmor" "AppArmor (not installed)"
    fi
    echo
}

check_auditd() {
    echo "6. Auditd"
    if systemctl is-active --quiet auditd 2>/dev/null; then
        mark_enabled "Auditd"
        systemctl status auditd --no-pager | grep Active || true
    else
        mark_disabled "auditd" "Auditd (inactive or not installed)"
        echo "Status: inactive or not installed"
    fi
    echo
}

check_rootkit_tools() {
    echo "7. Rootkit detection tools"
    if have_cmd rkhunter; then
        echo "- rkhunter is installed"
        mark_enabled "rkhunter"
    else
        echo "- rkhunter is not installed"
        mark_disabled "rkhunter" "rkhunter (not installed)"
    fi
    if have_cmd chkrootkit; then
        echo "- chkrootkit is installed"
        mark_enabled "chkrootkit"
    else
        echo "- chkrootkit is not installed"
        mark_disabled "chkrootkit" "chkrootkit (not installed)"
    fi
    echo
}

check_open_ports() {
    echo "8. Listening sockets"
    if have_cmd ss; then
        if run_root ss -tulnp; then
            mark_enabled "Listening sockets listed"
        else
            ss -tuln || true
            mark_warn "Process names for sockets require root"
        fi
    else
        mark_disabled "iproute2" "ss not available"
    fi
    echo
}

check_ssh_failed_logins() {
    echo "9. SSH failed login attempts"
    local log_file=""
    if [[ -f /var/log/auth.log ]]; then
        log_file=/var/log/auth.log
    elif [[ -f /var/log/secure ]]; then
        log_file=/var/log/secure
    fi

    if [[ -n "$log_file" ]]; then
        local failed_count=""
        if [[ -r "$log_file" ]]; then
            failed_count=$(grep -c "Failed password" "$log_file" || true)
        elif failed_count=$(run_root grep -c "Failed password" "$log_file" 2>/dev/null) || [[ "${failed_count}" =~ ^[0-9]+$ ]]; then
            :
        else
            failed_count=""
        fi
        if [[ "$failed_count" =~ ^[0-9]+$ ]]; then
            echo "Failed password attempts: $failed_count"
            mark_enabled "SSH Log Monitoring"
        else
            mark_warn "SSH log exists but is not readable"
            echo "Need permission to read $log_file"
        fi
    else
        mark_disabled "ssh-log-monitoring" "SSH Log Monitoring (auth log not found)"
    fi
    echo
}

check_ufw
check_unattended_upgrades
check_ssh
check_fail2ban
check_apparmor
check_auditd
check_rootkit_tools
check_open_ports
check_ssh_failed_logins

echo "=============================="
echo " Summary"
echo "=============================="
echo

if [[ ${#ENABLED_LABELS[@]} -gt 0 ]]; then
    echo "Enabled:"
    for item in "${ENABLED_LABELS[@]}"; do
        echo "  - $item"
    done
    echo
fi

if [[ ${#WARN_LABELS[@]} -gt 0 ]]; then
    echo "Warnings:"
    for item in "${WARN_LABELS[@]}"; do
        echo "  - $item"
    done
    echo
fi

if [[ ${#DISABLED_LABELS[@]} -gt 0 ]]; then
    echo "Missing or weak:"
    for item in "${DISABLED_LABELS[@]}"; do
        echo "  - $item"
    done
    echo
fi

if [[ ${#DISABLED_KEYS[@]} -gt 0 ]]; then
    declare -A FIX_SET=()
    FIX_ARGS=()
    for key in "${DISABLED_KEYS[@]}"; do
        if [[ -n "$key" && -z "${FIX_SET[$key]:-}" ]]; then
            FIX_SET[$key]=1
            FIX_ARGS+=("$key")
        fi
    done
    if [[ ${#FIX_ARGS[@]} -gt 0 ]]; then
        echo "Suggested fix command:"
        printf '  sudo %q' "${SCRIPT_DIR}/fix.sh"
        printf ' %q' "${FIX_ARGS[@]}"
        printf '\n'
        echo
    fi
fi

echo "=============================="
echo " Check Complete"
echo "=============================="
