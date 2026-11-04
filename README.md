# CertflowScope

> ⚠️ **v0.1，尚未在真實 Windows 環境完整驗證。** 請先在測試主機驗證再部署（見下方「狀態」）。
> 腳本內的識別名稱沿用 `certflow`（排程 `certflow-pull`、事件來源 `certflow`、`C:\ProgramData\certflow`）。

**Windows / IIS 憑證自動化：簽發一次，集中核准，每台自己領。**
不需要 Ansible、不需要 WinRM、不需要自己架伺服器，只用 win-acme + PowerShell + 一個共用資料夾。

> CertflowScope © 2026 Kerr — MIT License

## 解決什麼問題

公開憑證的有效期越來越短（目前常見 90 天），手動申請、手動匯入、手動換 IIS 綁定，台數一多就一定會漏。
CertflowScope 把流程拆成三段，每段都用 Windows 管理者熟悉的東西：

```
  中央一台 Windows                共用資料夾 (SMB)                  每台 IIS
 ┌──────────────┐  Export-Cert  ┌───────────────────┐  Pull-Cert  ┌──────────────┐
 │  win-acme    │ ────────────▶ │ staging\<id>      │             │ 排程 (SYSTEM) │
 │ 簽發／續簽    │               │   │ Publish-Cert  │ ◀────────── │ 每天看一次    │
 └──────────────┘               │   ▼  (人核准)      │   發現新版   │ 匯入→換綁定   │
                                │ released-canary\  │   ────────▶ │ 失敗自動回滾  │
                                │ released\         │             │ 回報狀態      │
                                │ status\<host>.json│ ◀────────── └──────────────┘
                                └───────────────────┘   Get-CertStatus 彙整
```

1. **簽發**：中央一台跑 win-acme，向 CA 申請與續簽（支援 Let's Encrypt，也支援需要 EAB 的商用 CA，例如 Sectigo）。
2. **核准**：簽好的憑證只會進 `staging\`，**不會自動推到任何一台**。管理者執行 `Publish-Cert.ps1` 才算發布；可先發給金絲雀群組。
3. **領取**：每台 IIS 的排程每天看一次，發現新版就匯入、把「使用舊憑證且名稱相符」的 HTTPS 綁定換成新的；任何一步失敗就**全部回滾**，並回報狀態。

## 特色

- **沒有任何伺服器要維護**：資料交換靠共用資料夾，權限靠 NTFS 與 AD 電腦群組。
- **預設需要人核准**，不會因為簽發成功就動到正式站台。
- **失敗回滾**：換綁定途中出錯，會把已換的綁定綁回舊憑證。
- **狀態一目了然**：`Get-CertStatus.ps1` 列出每台是否最新、失敗、逾時沒回報，也可推 Webhook。
- 相容 **Windows Server 2016 / 2019 / 2022**（Windows PowerShell 5.1）。
- 腳本都很短，容易讀、容易審查。

## 需求

- 中央簽發機：Windows，裝 [win-acme](https://www.win-acme.com/)。
- 每台 IIS：Windows Server 2016 以上、IIS（WebAdministration 模組）。
- 一個 SMB 共用資料夾，所有 IIS 的**電腦帳號**可讀、中央簽發機可寫。
- DNS 驗證用的 API（通配符憑證必須；例如 Cloudflare）。
- 簽發用的 CA 帳號；商用 CA 需要 EAB（Key ID 與 HMAC Key）。

## 快速開始

詳細步驟見 `docs/`。

1. **共用資料夾與權限** → `docs/architecture.md`
2. **中央簽發機設定 win-acme，簽發後呼叫 `Export-Cert.ps1`** → `docs/win-acme-setup.md`
3. **在一台測試用 IIS 安裝代理** → `docs/iis-agent.md`
   ```powershell
   Copy-Item agent.example.psd1 agent.psd1   # 改 SharePath、CertId
   .\Install-Agent.ps1 -ConfigPath .\agent.psd1 -RunNow
   ```
4. **核准發布**
   ```powershell
   .\Publish-Cert.ps1 -Id example.com -Channel released-canary   # 先給金絲雀
   .\Publish-Cert.ps1 -Id example.com -Channel released          # 確認後全部
   ```
5. **看狀態**：`.\Get-CertStatus.ps1`

## 目錄

| 路徑 | 用途 |
|---|---|
| `windows/Export-Cert.ps1` | 中央：win-acme 簽好後呼叫，打包 PFX 放進 `staging\` |
| `windows/Publish-Cert.ps1` | 中央：管理者核准／撤回 |
| `windows/Install-Agent.ps1` | 每台：安裝代理與排程 |
| `windows/Pull-Cert.ps1` | 每台：領取、匯入、換綁定、回滾、回報 |
| `windows/Get-CertStatus.ps1` | 中央：彙整所有台狀態 |
| `linux/` | 規劃中（nginx 等 Linux 目標） |
| `docs/` | 架構、設定、安全說明 |

## 安全注意事項（請務必讀）

- PFX 與其密碼都放在共用資料夾，**等同私鑰**。請只授權需要的電腦群組讀取，並對資料夾啟用稽核。
- 通配符憑證會讓每台 IIS 都拿到同一把私鑰；一台被入侵，影響所有使用該憑證的站台。能用單張憑證就用單張。
- 設定檔（`*.psd1`）、PFX、密碼檔已在 `.gitignore`，**不要把它們放進任何 repo**。
- 詳見 `docs/security.md`。

## 狀態

**v0.1（尚未在真實 Windows 環境完整驗證）**。腳本依 Windows PowerShell 5.1 撰寫，請先在測試主機驗證再部署。
歡迎回報問題與貢獻，見下方。

## 授權與致謝

MIT License。散布本軟體或其實質部分（含修改版）時，必須保留 `LICENSE` 中的著作權與授權聲明。
Copyright (c) 2026 Kerr (kerr20801).
