<#
.SYNOPSIS
  管理者核准：把 staging\<Id> 發布到 released（全部）或 released-canary（先給金絲雀群組）。
.DESCRIPTION
  各台 IIS 的代理只會讀 released / released-canary，不會讀 staging。所以「發布」就是核准。
  建議流程：先 -Channel released-canary，確認金絲雀那幾台正常，再 -Channel released。
  -Unpublish 可撤回（代理下次執行時看不到發布版，不會再動；已換上的不會自動還原）。
.EXAMPLE
  .\Publish-Cert.ps1 -Id example.com -Channel released-canary
  .\Publish-Cert.ps1 -Id example.com -Channel released
.NOTES
  Copyright (c) 2026 Kerr (kerr20801) - MIT License
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Id,
    [ValidateSet('released','released-canary')][string]$Channel = 'released',
    [switch]$Unpublish,
    [switch]$Force,
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'central.psd1')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CertFlow.Common.ps1')

Write-CfLog -Message (Get-CfCredit)
if (-not (Test-CfId $Id)) { throw "Id 格式不正確：$Id" }
$share = (Get-CfConfig -Path $ConfigPath).SharePath
$dest  = Join-Path $share "$Channel\$Id"

if ($Unpublish) {
    if (Test-Path $dest) {
        Remove-Item -Path $dest -Recurse -Force
        Write-CfLog -Message "已撤回 $Channel\$Id"
    } else { Write-CfLog -Message "$Channel\$Id 本來就沒有發布" }
    return
}

$src = Join-Path $share "staging\$Id"
$m = Read-CfManifest -Dir $src
if ($null -eq $m) { throw "staging\$Id 沒有 manifest.json，無法發布" }
if ([datetime]::Parse($m.notAfter).ToUniversalTime() -lt (Get-Date).ToUniversalTime().AddDays(1)) { throw '此憑證已過期或即將過期，拒絕發布' }

Write-Host ''
Write-Host "  憑證：$($m.id)"
Write-Host "  指紋：$($m.thumbprint)"
Write-Host "  名稱：$($m.dnsNames -join ', ')"
Write-Host "  有效：$($m.notBefore)  ～  $($m.notAfter)"
Write-Host "  發布到：$Channel"
$cur = Read-CfManifest -Dir $dest
if ($cur) { Write-Host "  目前已發布的指紋：$($cur.thumbprint)（將被取代）" }
Write-Host ''
if (-not $Force) {
    $a = Read-Host '確認發布？(y/N)'
    if ($a -notmatch '^(y|yes)$') { Write-CfLog -Message '已取消'; return }
}

$tmp = Join-Path $share "$Channel\.$Id.new"
if (Test-Path $tmp) { Remove-Item -Path $tmp -Recurse -Force }
New-Item -ItemType Directory -Path (Split-Path $tmp) -Force | Out-Null
Copy-Item -Path $src -Destination $tmp -Recurse -Force
if (Test-Path $dest) {
    $arch = Join-Path $share "archive\$Id\published-$(Get-Date -Format 'yyyyMMddHHmmss')"
    New-Item -ItemType Directory -Path (Split-Path $arch) -Force | Out-Null
    Move-Item -Path $dest -Destination $arch
}
Move-Item -Path $tmp -Destination $dest
Write-CfLog -Message "已發布 $Id → $Channel（指紋 $($m.thumbprint)，操作者 $env:USERDOMAIN\$env:USERNAME）"
