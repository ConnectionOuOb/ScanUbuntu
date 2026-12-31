# ScanUbuntu

Local Ubuntu audit and hardening helpers. These scripts inspect or change **this host only**. They are defensive tools, not a remote scanner or exploit kit.

- [English](README.md)
- [繁體中文](README.zh-TW.md)

## Scripts

| Script | Purpose | Usage |
| --- | --- | --- |
| `scan.sh` | Read-only checks for UFW, unattended upgrades, SSH, Fail2ban, AppArmor, Auditd, rootkit tools, listening sockets, and SSH auth logs | `./scan.sh` |
| `fix.sh` | Installs and enables named local controls | `sudo ./fix.sh ufw fail2ban` |
| `firewall.sh` | Allows SSH, then interactively offers UFW rules for other local listeners | `sudo ./firewall.sh` |

## Recommended flow

1. `./scan.sh`
2. Review the suggested `fix.sh` command
3. `sudo ./firewall.sh` if you want to adjust UFW

`scan.sh` does not modify the system. `fix.sh` and `firewall.sh` require root and change local packages, services, SSH drop-in settings, or UFW.

## SSH notes

`scan.sh` reports `PermitRootLogin yes` as a finding. `fix.sh ssh` writes `/etc/ssh/sshd_config.d/99-scanubuntu.conf` with `PermitRootLogin prohibit-password` after backing up any existing drop-in. It does not disable password authentication automatically.

`fix.sh ufw` allows the configured SSH port **before** enabling UFW.

## Security

- No remote targets, credential capture, persistence, or exploit features
- Component names are allowlisted
- Privileged commands are explicit
- Run only on hosts you administer

## Checks

```bash
bash -n scan.sh fix.sh firewall.sh
shellcheck scan.sh fix.sh firewall.sh
./scan.sh --help
./scan.sh
```

## License

No license file is included. All rights reserved unless a license is added later.
