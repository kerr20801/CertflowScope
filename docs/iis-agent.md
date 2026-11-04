# IIS 代理

## 安裝
```powershell
Copy-Item agent.example.psd1 agent.psd1     # 修改 SharePath、CertId、Channel
.\Install-Agent.ps1 -ConfigPath .\agent.psd1 -RunNow
```
代理會被複製到 `C:\ProgramData\certflow`（僅 SYSTEM 與 Administrators 可存取），並建立每日排程（`certflow-pull`，SYSTEM，加 0～60 分鐘隨機延遲）。

## 先用 DryRun 看它會做什麼
```powershell
& "C:\ProgramData\certflow\Pull-Cert.ps1" -DryRun
```
只列出會匯入什麼、會換哪些綁定，不會改任何東西。

## 換綁定的規則
找出 **HTTPS 綁定中，目前使用的憑證與新憑證「有重疊的名稱」** 的綁定，換成新憑證。
- 指向不存在憑證的綁定會略過並警告。
- 設定 `Sites` 可只處理指定站台。
- 任何一個綁定換失敗，會把本次已換的全部綁回舊憑證（回滾），回報 `failed`。

## 驗證清單（上線前請在測試主機做）
- [ ] 確認 SYSTEM 能讀共用資料夾（電腦帳號已授權）
- [ ] DryRun 的輸出符合預期
- [ ] 真的跑一次，確認網站用新憑證（瀏覽器或 `openssl s_client`）
- [ ] 故意放一個壞的 PFX／錯的密碼，確認會拒絕匯入並回報 failed
- [ ] 確認 Windows Server 2016 能匯入 PFX（`Export-Cert.ps1` 會嘗試用 TripleDES）

## 疑難排解
- 記錄：`C:\ProgramData\certflow\logs\`，以及事件檢視器 → Application → 來源 `certflow`。
- `無法存取共用資料夾`：檢查電腦帳號權限與 SMB 共用權限。
- `匯入失敗`：多半是 PFX 加密格式與 OS 不相容，或密碼檔內容不對。
