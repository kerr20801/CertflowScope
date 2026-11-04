# 中央簽發機：win-acme 設定

> win-acme 的參數名稱會因版本而異。以下是設定重點；實際參數請對照你使用版本的官方文件，
> 商用 CA（例如 Sectigo）請同時參考 CA 提供的 win-acme 說明。

## 1. 私鑰必須可匯出
`Export-Cert.ps1` 要從憑證庫匯出 PFX，所以 win-acme 存憑證時私鑰必須設為可匯出（設定檔 `settings.json` 的 Store / CertificateStore 區段，
有「私鑰可匯出」類的選項）。沒設會在匯出時報「沒有私鑰」。

## 2. 註冊 CA 帳號
- Let's Encrypt：預設即可。
- 需要 EAB 的商用 CA：指定該 CA 的 ACME 目錄網址，並提供 EAB Key ID 與 HMAC Key（win-acme 有對應參數）。
  **EAB 是機密**，不要寫進腳本、不要貼進 issue。DV、OV、EV 通常是不同的目錄網址與不同的 EAB。

## 3. 驗證方式
- 單一網域可用 HTTP-01。
- **通配符憑證必須 DNS-01**：選用你 DNS 服務的外掛（例如 Cloudflare），API Token 只給目標網域的 DNS 編輯權限。

## 4. 安裝步驟（簽發成功後呼叫 Export-Cert.ps1）
使用 win-acme 的「Script」安裝外掛，指向 `Export-Cert.ps1`，並傳入：
```
-Id <憑證代號> -Thumbprint {CertThumbprint} -StoreName {StorePath}
```
（代號 `{CertThumbprint}`、`{StorePath}` 依 win-acme 版本確認。）

## 5. 計費與申請次數（付費 CA）
付費 CA 可能在「第一次申請某網域」時開始計費，重簽也可能有次數限制。**不要為了測試隨便簽。**
請先向 CA／代理商確認：誰負責把網域加入訂閱、期限從何時起算、一年內重簽是否不限次數。
