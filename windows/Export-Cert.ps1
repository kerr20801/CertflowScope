<#
.SYNOPSIS
  win-acme 簽發／續簽成功後呼叫：把憑證打包成 PFX，放到共用資料夾的 staging\<Id>\（尚未發布）。
.DESCRIPTION
  由 win-acme 的「Script」安裝外掛呼叫。本腳本只負責「打包並放進 staging」，不會讓任何 IIS 立刻更新；
  要由管理者執行 Publish-Cert.ps1 核准後，各台 IIS 才會領取。
  - PFX 密碼為隨機產生，放在同一資料夾的 pfx.pass（靠資料夾 NTFS 權限保護，與 PFX 同等敏感）。
  - 優先使用 TripleDES-SHA1 加密，Windows Server 2016 才匯入得進去（若本機 PowerShell 支援該選項）。
.EXAMPLE
  wacs.exe ... --installation script --script "C:\certflow\Export-Cert.ps1" `
    --scriptparameters "-Id example.com -Thumbprint {CertThumbprint} -StoreName {StorePath}"
  （win-acme 的參數代號依版本而異，請對照你使用版本的官方文件。）
.NOTES
  Copyright (c) 2026 Kerr (kerr20801) - MIT License
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Id,
    [Parameter(Mandatory)][string]$Thumbprint,
    [string]$StoreName = 'WebHosting',
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'central.psd1')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CertFlow.Common.ps1')

Write-CfLog -Message (Get-CfCredit)
if (-not (Test-CfId $Id))                { throw "Id 格式不正確：$Id" }
if (-not (Test-CfThumbprint $Thumbprint)) { throw "Thumbprint 格式不正確" }
$cfg   = Get-CfConfig -Path $ConfigPath
$share = $cfg.SharePath
if (-not (Test-Path $share)) { throw "共用資料夾無法存取：$share" }

$cert = $null
foreach ($store in @($StoreName, 'WebHosting', 'My')) {
    $p = "Cert:\LocalMachine\$store\$($Thumbprint.ToUpper())"
    if (Test-Path $p) { $cert = Get-Item $p; break }
}
if ($null -eq $cert) { throw "在本機憑證庫找不到指紋 $Thumbprint" }
if (-not $cert.HasPrivateKey) { throw '此憑證沒有私鑰，無法匯出（win-acme 需設定私鑰可匯出，見 docs/win-acme-setup.md）' }
if ($cert.NotAfter -lt (Get-Date).AddDays(1)) { throw '憑證已過期或即將過期，拒絕匯出' }

$staging = Join-Path $share "staging\$Id"
$work    = Join-Path $share "staging\.$Id.new"
if (Test-Path $work) { Remove-Item -Path $work -Recurse -Force }
New-Item -ItemType Directory -Path $work -Force | Out-Null

$password = New-CfRandomPassword
$secure   = ConvertTo-SecureString -String $password -AsPlainText -Force
$pfxPath  = Join-Path $work "$Id.pfx"
$exportArgs = @{ Cert = $cert; FilePath = $pfxPath; Password = $secure }
if ((Get-Command Export-PfxCertificate).Parameters.ContainsKey('CryptoAlgorithmOption')) {
    $exportArgs['CryptoAlgorithmOption'] = 'TripleDES_SHA1'
} else {
    Write-CfLog -Level WARN -Message '本機 Export-PfxCertificate 不支援 CryptoAlgorithmOption，使用系統預設加密（Windows Server 2016 目標可能需要改用較新的匯出主機）'
}
Export-PfxCertificate @exportArgs | Out-Null
Set-Content -Path (Join-Path $work 'pfx.pass') -Value $password -Encoding ASCII -NoNewline

$manifest = [ordered]@{
    id = $Id; thumbprint = $cert.Thumbprint.ToUpper(); subject = $cert.Subject
    dnsNames = @($cert.DnsNameList | ForEach-Object { $_.Unicode })
    notBefore = $cert.NotBefore.ToUniversalTime().ToString('s') + 'Z'
    notAfter  = $cert.NotAfter.ToUniversalTime().ToString('s') + 'Z'
    createdAt = (Get-Date).ToUniversalTime().ToString('s') + 'Z'
    source = 'win-acme'; certflowVersion = '0.1.0'
}
$manifest | ConvertTo-Json | Set-Content -Path (Join-Path $work 'manifest.json') -Encoding UTF8

# 舊的 staging 換進 archive，新的換上來
$archive = Join-Path $share "archive\$Id"
if (Test-Path $staging) {
    $old = Read-CfManifest -Dir $staging
    $oldTp = if ($old) { $old.thumbprint } else { (Get-Date -Format 'yyyyMMddHHmmss') }
    if (-not (Test-Path $archive)) { New-Item -ItemType Directory -Path $archive -Force | Out-Null }
    $dest = Join-Path $archive $oldTp
    if (Test-Path $dest) { Remove-Item -Path $dest -Recurse -Force }
    Move-Item -Path $staging -Destination $dest
}
Move-Item -Path $work -Destination $staging
Write-CfLog -Message "已匯出至 staging：$Id  指紋 $($manifest.thumbprint)  到期 $($manifest.notAfter)。請執行 Publish-Cert.ps1 -Id $Id 核准發布。"

if ($cfg.ContainsKey('WebhookUrl') -and $cfg.WebhookUrl) {
    try {
        $body = @{ text = "certflow：$Id 的新憑證已在 staging（到期 $($manifest.notAfter)），請核准發布。" } | ConvertTo-Json
        Invoke-RestMethod -Uri $cfg.WebhookUrl -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
    } catch { Write-CfLog -Level WARN -Message "通知失敗：$($_.Exception.Message)" }
}
