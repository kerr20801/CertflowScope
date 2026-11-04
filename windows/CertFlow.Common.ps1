<#
  certflow - Windows 共用函式
  Copyright (c) 2026 Kerr (kerr20801)
  Licensed under the MIT License (see LICENSE). 散布本軟體或其實質部分時，須保留此著作權聲明。

  相容 Windows PowerShell 5.1（Windows Server 2016 / 2019 / 2022）。不使用 PowerShell 7 專屬語法。
#>

$script:CertFlowVersion = '0.1.0'
$script:CertFlowCredit  = "CertflowScope $($script:CertFlowVersion) - (c) 2026 Kerr - MIT License"
$script:EventSource     = 'certflow'

function Get-CfCredit { return $script:CertFlowCredit }

function Write-CfLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO','WARN','ERROR')][string]$Level = 'INFO',
        [string]$LogDir = (Join-Path $env:ProgramData 'certflow\logs')
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Write-Host $line
    try {
        if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
        Add-Content -Path (Join-Path $LogDir ('certflow-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))) -Value $line -Encoding UTF8
    } catch { }
    try {
        if ([System.Diagnostics.EventLog]::SourceExists($script:EventSource)) {
            $type = switch ($Level) { 'ERROR' { 'Error' } 'WARN' { 'Warning' } default { 'Information' } }
            Write-EventLog -LogName Application -Source $script:EventSource -EntryType $type -EventId 1000 -Message $Message
        }
    } catch { }
}

function Get-CfConfig {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $Path)) { throw "找不到設定檔：$Path" }
    return Import-PowerShellDataFile -Path $Path
}

# 憑證代號只允許安全字元（會拿來組路徑，避免路徑穿越）
function Test-CfId {
    param([Parameter(Mandatory)][string]$Id)
    return ($Id -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,98}$') -and ($Id -notmatch '\.\.')
}

function Test-CfThumbprint {
    param([Parameter(Mandatory)][string]$Thumbprint)
    return $Thumbprint -match '^[0-9A-Fa-f]{40}$'
}

function ConvertTo-CfSecureString {
    param([Parameter(Mandatory)][string]$Path)
    $plain = (Get-Content -Path $Path -TotalCount 1 -ErrorAction Stop).Trim()
    if (-not $plain) { throw "密碼檔是空的：$Path" }
    return ConvertTo-SecureString -String $plain -AsPlainText -Force
}

function New-CfRandomPassword {
    param([int]$Length = 32)
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'.ToCharArray()
    $bytes = New-Object byte[] $Length
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $sb = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) { [void]$sb.Append($chars[$b % $chars.Length]) }
    return $sb.ToString()
}

function Read-CfManifest {
    param([Parameter(Mandatory)][string]$Dir)
    $p = Join-Path $Dir 'manifest.json'
    if (-not (Test-Path $p)) { return $null }
    return (Get-Content -Path $p -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# 狀態檔：每台一個，放在共用資料夾 status\，由 Get-CertStatus.ps1 彙整
function Write-CfStatus {
    param(
        [Parameter(Mandatory)][string]$SharePath,
        [Parameter(Mandatory)][string]$CertId,
        [Parameter(Mandatory)][ValidateSet('up-to-date','updated','no-release','failed')][string]$State,
        [string]$Thumbprint = '',
        [string]$NotAfter = '',
        [string]$Message = '',
        [int]$BindingsChanged = 0
    )
    try {
        $dir = Join-Path $SharePath 'status'
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $obj = [ordered]@{
            host = $env:COMPUTERNAME; certId = $CertId; state = $State; thumbprint = $Thumbprint
            notAfter = $NotAfter; message = $Message; bindingsChanged = $BindingsChanged
            reportedAt = (Get-Date).ToString('s'); agentVersion = $script:CertFlowVersion
        }
        $json = $obj | ConvertTo-Json
        $tmp = Join-Path $dir ("{0}.{1}.tmp" -f $env:COMPUTERNAME, $CertId)
        Set-Content -Path $tmp -Value $json -Encoding UTF8
        Move-Item -Path $tmp -Destination (Join-Path $dir ("{0}.{1}.json" -f $env:COMPUTERNAME, $CertId)) -Force
    } catch {
        Write-CfLog -Level WARN -Message "狀態回報失敗（不影響憑證更新）：$($_.Exception.Message)"
    }
}
