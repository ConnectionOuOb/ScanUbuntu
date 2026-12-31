# ScanUbuntu

本機 Ubuntu 稽核與強化輔助工具。這些腳本只檢查或變更**目前這台主機**，屬於防禦用途，不是遠端掃描或攻擊工具。

- [English](README.md)
- [繁體中文](README.zh-TW.md)

## 腳本

| 腳本 | 用途 | 用法 |
| --- | --- | --- |
| `scan.sh` | 唯讀檢查 UFW、自動更新、SSH、Fail2ban、AppArmor、Auditd、rootkit 工具、本機監聽埠與 SSH 認證記錄 | `./scan.sh` |
| `fix.sh` | 安裝並啟用指定的本機防護元件 | `sudo ./fix.sh ufw fail2ban` |
| `firewall.sh` | 先允許 SSH，再互動詢問是否開放其他本機監聽埠 | `sudo ./firewall.sh` |

## 建議流程

1. 執行 `./scan.sh`
2. 檢視建議的 `fix.sh` 指令
3. 若要調整 UFW，再執行 `sudo ./firewall.sh`

`scan.sh` 不會修改系統。`fix.sh` 與 `firewall.sh` 需要 root，會變更本機套件、服務、SSH drop-in 設定或 UFW。

## SSH 說明

`scan.sh` 會把 `PermitRootLogin yes` 列為問題。`fix.sh ssh` 會先備份既有 drop-in，再寫入 `/etc/ssh/sshd_config.d/99-scanubuntu.conf`，設定 `PermitRootLogin prohibit-password`。它不會自動關閉密碼登入。

`fix.sh ufw` 會在啟用 UFW **之前**先允許目前的 SSH 埠。

## 安全

- 不含遠端目標、憑證擷取、持久化或漏洞利用功能
- 元件名稱採允許清單
- 需要權限的指令會明確執行
- 僅能在你管理的主機上使用

## 檢查

```bash
bash -n scan.sh fix.sh firewall.sh
shellcheck scan.sh fix.sh firewall.sh
./scan.sh --help
./scan.sh
```

## 授權

本儲存庫未附授權檔。在另行加入授權之前，保留所有權利。
