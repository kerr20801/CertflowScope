    > ⚠️ **v0.1（測試版）**：腳本依 Windows PowerShell 5.1 撰寫，請先在測試主機跑過驗證再推到正式機。
    > 內部識別名稱沿用 `certflow`（排程 `certflow-pull`、路徑 `C:\ProgramData\certflow`）。

    **Windows / IIS 憑證自動化派送：中央簽發一次 → 管理者金絲雀核准 → 每台 IIS 自動領取並安全替換。**

    不需要 Ansible、不用開 WinRM / SSH 防火牆，也不用額外架設中控伺服器。完全利用 Windows 企業內網原生機制：**PowerShell + SMB 共用資料夾 + AD
    電腦帳號**。

    ---

    ## 💡 為什麼要寫這個？解決什麼痛點？

    隨著公開憑證效期縮短至 90 天（未來更將壓縮到 **47 天**），管理十幾台 IIS 若每次手動 RDP 換憑證既耗時又容易出錯：

    1. **零橫向連線（免開 WinRM / SSH）**：改採 **Pull 模式**，各台 IIS 定時主動去共用資料夾領取，符合嚴格內網資安規範。
    2. **免寫死帳密**：排程以 `NT AUTHORITY\SYSTEM` 執行，存取 SMB 時自動帶入 **AD 電腦帳號（`DOMAIN\HOST$`）**，完全不存明文密碼。
    3. **金絲雀閘門防翻車**：新憑證先放 `staging\`，需管理者手動核准才發布，可先推給 `released-canary` 測試台驗證。
    4. **換綁失敗自動回滾**：IIS 更新 HTTPS Binding 只要發生異常，立即退回舊憑證並寫入錯誤紀錄，避免網站離線。

    ---

    ## 🏗️ 運作架構

    > **Diagram exceeds terminal width (278 > 147 cols)**
    > Displayed as code block. Widen terminal to view inline.

    ```mermaid
    flowchart LR
        UP["中央簽發機<br/>sectigo-caas-kit / win-acme<br/>或手動放入 PFX"] -->|Export-Cert| STG["SMB 共用<br/>staging\&lt;id&gt;"]
        STG -->|Publish-Cert<br/>管理者核准| CAN["released-canary\<br/>(金絲雀測試)"]
        CAN -->|驗證無誤| REL["released\<br/>(正式發布)"]
        REL -->|Pull-Cert<br/>每日 SYSTEM 排程| IIS["各台 IIS 主機<br/>比對指紋 → 匯入換綁<br/>失敗自動回滾"]
        IIS -->|回報 JSON| STAT["status\&lt;host&gt;.json"]
        STAT --> MON["Get-CertStatus.ps1<br/>中央彙整監控"]
    ```

    ---

    ## ⚡ 3 步驟快速上手

    ### 步驟 1：建立 SMB 共用資料夾（只需做一次）

    建立一個共用資料夾（例如 `\\nas\certs`）：
    - **中央簽發機**：賦予 **讀寫（Modify）** 權限
    - **IIS 伺服器群組（AD 電腦帳號）**：賦予 **唯讀（Read）** 權限（僅 `status\` 允許寫入回報）

    ### 步驟 2：在各台 IIS 安裝代理（只需做一次）

    將 `windows/` 資料夾複製到 IIS 主機，編輯 `agent.psd1` 填入共用路徑，以「系統管理員身分」開啟 PowerShell 執行：

    ```powershell
    # 建立本機 SYSTEM 排程，自動定期檢查並套用新憑證
    .\Install-Agent.ps1 -ConfigPath .\agent.psd1 -RunNow
    ```

    ### 步驟 3：中央發布憑證（每次換證時）

    上游簽發完成放入 `staging\` 後，管理者在中央機執行核准：

    ```powershell
    # 1. 先發給金絲雀（測試台）試水溫
    .\Publish-Cert.ps1 -Id "example.com" -Channel released-canary

    # 2. 測試沒問題，全數正式發布
    .\Publish-Cert.ps1 -Id "example.com" -Channel released

    # 3. 彙整查看全機群換證狀態
    .\Get-CertStatus.ps1
    ```

    ---

    ## 📋 系統需求

    - **IIS 伺服器**：Windows Server 2016 / 2019 / 2022（內建 PowerShell 5.1）。
    - **檔案伺服器**：任意支援 AD 權限的 SMB 共用資料夾。
    - **中央簽發機**：可搭配 [`sectigo-caas-kit`](https://github.com/kerr20801/sectigo-caas-kit) 或 [win-acme](https://www.win-acme.com/)
    自動續簽；若向廠商購買現成 PFX 亦可直接丟進 `staging\`。

    ---

    ## 📁 檔案說明

    | 腳本路徑 | 執行位置 | 功能說明 |
    | --- | --- | --- |
    | `windows/Install-Agent.ps1` | **每台 IIS** | 建立本機定時拉取排程（只需跑一次） |
    | `windows/Pull-Cert.ps1` | **每台 IIS** | 排程核心：指紋比對、匯入、換綁定、失敗回滾與狀態回報 |
    | `windows/Publish-Cert.ps1` | **中央管理員** | 核准發布憑證至 `released-canary` 或 `released` |
    | `windows/Get-CertStatus.ps1` | **中央管理員** | 一鍵檢視全機群更新狀態（最新／待更新／失敗） |
    | `windows/Export-Cert.ps1` | **中央簽發機** | 續簽完成後自動打包匯出至 `staging\`（選配） |

    ---

    ## 🕒 推薦排程配置（相容 90 天與未來 47 天短效期）

    因為上游續簽工具與 `Pull-Cert.ps1` **皆內建效期／指紋比對（無新版直接 `Exit 0`
    不動作）**，建議採「**每日檢查、人工核准放行**」，比每月只跑一次更能從容應對 47 天短效期與臨時補發：

    | 主機角色 | 建議頻率 | 建議時間 | 運作說明 |
    | --- | --- | --- | --- |
    | **中央簽發機** | **每日** | 凌晨 02:00 | 效期小於門檻（如 30 天 / 15 天）才真正向 CA 續簽並輸出至 `staging\`。 |
    | **Canary 測試台** | **每日** | 凌晨 03:00 | 管理者執行 `Publish-Cert` 推入 `released-canary\` 後，隔天凌晨自動套用驗證。 |
    | **Production 正式機** | **每日** | 凌晨 03:30 | 測試台觀察無誤後，管理者推入 `released\`，正式機於非尖峰時段自動拉取換綁。 |

    ### 排程防呆 3 重點

    1. **加上隨機延遲（Random Delay）**：若超過 20 台 IIS，建議在 Windows 工作排程勾選「延遲工作最多達 `15 分鐘`」，避免同一秒湧入打滿 SMB 連線。
    2. **執行身分唯一指名 `NT AUTHORITY\SYSTEM`**：切勿使用個人 AD 帳號（避免密碼過期導致排程失效），使用 `SYSTEM` 才會自動帶入電腦帳號
    `DOMAIN\HOST$`。
    3. **指紋相同絕不重綁**：`Pull-Cert.ps1` 比對到 Thumbprint 一致會直接結束，不會無謂重置 IIS 繫結。

    ---

    ## 🔒 資安提醒

    1. **嚴格收緊 NTFS / SMB 權限**：PFX 等同私鑰，切勿開 `Everyone`，務必只授權「IIS 電腦帳號群組」唯讀、中央簽發機寫入。
    2. **勿將機密提交至 Git**：`*.psd1`、PFX 與密碼檔皆已列入 `.gitignore`。
    3. 進階網域權限與完整架構細節請參考 `docs/` 目錄。
  ──────
