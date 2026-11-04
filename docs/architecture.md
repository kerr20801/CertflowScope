# 架構

## 共用資料夾結構
```
\\certsrv\certflow\
├─ staging\<id>\            簽好、尚未核准（Export-Cert.ps1 寫入）
│    ├─ <id>.pfx            PFX（TripleDES-SHA1，Server 2016 可匯入）
│    ├─ pfx.pass            隨機密碼（與 PFX 同等敏感）
│    └─ manifest.json       指紋、名稱、有效期
├─ released-canary\<id>\    核准給金絲雀群組
├─ released\<id>\           核准給全部
├─ status\<host>.<id>.json  各台回報
└─ archive\<id>\            舊版（staging 被取代、released 被取代時移入）
```

## 權限建議（NTFS ＋ 共用權限）

| 主體 | staging | released-canary | released | status | archive |
|---|---|---|---|---|---|
| 中央簽發機（電腦帳號或服務帳號） | 寫 | 寫 | 寫 | 讀 | 寫 |
| 管理者群組（執行 Publish） | 讀 | 寫 | 寫 | 讀 | 寫 |
| `certflow-canary`（電腦群組） | 無 | 讀 | 無 | 寫 | 無 |
| `certflow-agents`（電腦群組） | 無 | 無 | 讀 | 寫 | 無 |

- 代理以 SYSTEM 執行，對網路資源使用**電腦帳號**（`HOSTNAME$`）。把 IIS 的電腦帳號加入 AD 群組即可授權。
- 每台建議只能寫自己的 status 檔（可用資料夾權限限制，或接受「同群組可互相覆寫狀態」的風險）。

## 為什麼用「拉」而不是「推」

- 不需要在每台 IIS 開放遠端管理（WinRM）或存放管理者帳密。
- 中央被入侵時，攻擊者還需要通過「發布」才能讓各台更新（但請注意：能寫 `released\` 的人等於能指定各台使用哪張憑證，務必限縮）。
- 各台離線一陣子，上線後會自己補上。

## 狀態值

`up-to-date` 已是最新／`updated` 本次已更換／`no-release` 尚無發布版／`failed` 失敗（見訊息）。
