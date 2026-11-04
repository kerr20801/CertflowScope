<#
.SYNOPSIS
  彙整所有 IIS 的憑證狀態：每台目前的指紋是否等於已發布版、是否逾時沒回報、有沒有失敗。
.EXAMPLE
  .\Get-CertStatus.ps1                       # 列表
  .\Get-CertStatus.ps1 -WebhookUrl https://... # 有問題時推一則訊息（Mattermost/Slack 相容）
.NOTES
  Copyright (c) 2026 Kerr (kerr20801) - MIT License
  結束碼：0 全部正常；1 有失敗或逾時或落後。可直接放進監控。
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'central.psd1'),
    [string]$Channel = 'released',
    [int]$StaleHours = 36,
    [string]$WebhookUrl = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CertFlow.Common.ps1')

$share = (Get-CfConfig -Path $ConfigPath).SharePath
$rows = @()
foreach ($f in (Get-ChildItem -Path (Join-Path $share 'status') -Filter '*.json' -ErrorAction SilentlyContinue)) {
    $s = Get-Content -Path $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    $rel = Read-CfManifest -Dir (Join-Path $share "$Channel\$($s.certId)")
    $age = ((Get-Date) - [datetime]::Parse($s.reportedAt)).TotalHours
    $issue = ''
    if ($s.state -eq 'failed') { $issue = '失敗' }
    elseif ($age -gt $StaleHours) { $issue = "逾時未回報（{0:N0} 小時）" -f $age }
    elseif ($rel -and $s.state -ne 'no-release' -and $s.thumbprint -ne $rel.thumbprint) { $issue = '落後（不是已發布版）' }
    $rows += [pscustomobject]@{ Host = $s.host; Cert = $s.certId; State = $s.state; Thumbprint = $s.thumbprint; NotAfter = $s.notAfter; Reported = $s.reportedAt; Issue = $issue; Message = $s.message }
}
Write-Host (Get-CfCredit)
$rows | Sort-Object Host, Cert | Format-Table Host, Cert, State, NotAfter, Reported, Issue, Message -AutoSize
$bad = @($rows | Where-Object { $_.Issue })
if ($bad.Count -gt 0 -and $WebhookUrl) {
    $head  = ("certflow：{0} 台有問題" -f $bad.Count)
    $lines = ($bad | ForEach-Object { "- {0} / {1}：{2} {3}" -f $_.Host, $_.Cert, $_.Issue, $_.Message }) -join "`n"
    $text  = $head + "`n" + $lines
    $body = @{ text = $text } | ConvertTo-Json
    Invoke-RestMethod -Uri $WebhookUrl -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
}
if ($bad.Count -gt 0) { exit 1 } else { exit 0 }
