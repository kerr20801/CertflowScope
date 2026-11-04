<#
.SYNOPSIS
  在一台 IIS 上安裝 certflow 代理：複製腳本、建立事件來源、建立每日排程（以 SYSTEM 執行）。
.EXAMPLE
  # 先把 agent.example.psd1 複製成 agent.psd1 並改好，再以系統管理員身分執行：
  .\Install-Agent.ps1 -ConfigPath .\agent.psd1 -RunNow
.NOTES
  Copyright (c) 2026 Kerr (kerr20801) - MIT License
  需要系統管理員。排程時間會加 0~60 分鐘的隨機延遲，避免多台同時讀共用資料夾。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ConfigPath,
    [string]$InstallDir = (Join-Path $env:ProgramData 'certflow'),
    [string]$TaskTime = '02:30',
    [string]$TaskName = 'certflow-pull',
    [switch]$RunNow,
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CertFlow.Common.ps1')

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw '請以系統管理員身分執行'
}
Write-CfLog -Message (Get-CfCredit)

if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-CfLog -Message "已移除排程 $TaskName（腳本與記錄保留在 $InstallDir）"
    return
}

# 1. 複製腳本與設定到本機固定位置，並限制只有 SYSTEM 與 Administrators 可存取
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
foreach ($f in 'CertFlow.Common.ps1', 'Pull-Cert.ps1') { Copy-Item -Path (Join-Path $PSScriptRoot $f) -Destination $InstallDir -Force }
Copy-Item -Path $ConfigPath -Destination (Join-Path $InstallDir 'agent.psd1') -Force
& icacls.exe $InstallDir /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null

# 2. 事件記錄來源
if (-not [System.Diagnostics.EventLog]::SourceExists('certflow')) { New-EventLog -LogName Application -Source 'certflow' }

# 3. 先驗證設定（以 DryRun 跑一次，不改任何東西）
$cfg = Get-CfConfig -Path (Join-Path $InstallDir 'agent.psd1')
if (-not (Test-Path $cfg.SharePath)) { Write-CfLog -Level WARN -Message "目前無法存取共用資料夾 $($cfg.SharePath)：SYSTEM 是以『電腦帳號』連線，請確認共用與 NTFS 權限有授權此電腦（見 docs/iis-agent.md）" }

# 4. 排程：每日一次，SYSTEM，加隨機延遲
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -ConfigPath "{1}"' -f (Join-Path $InstallDir 'Pull-Cert.ps1'), (Join-Path $InstallDir 'agent.psd1'))
$trigger = New-ScheduledTaskTrigger -Daily -At $TaskTime -RandomDelay (New-TimeSpan -Minutes 60)
$princ   = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$set     = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $princ -Settings $set -Force | Out-Null
Write-CfLog -Message "已建立排程 $TaskName（每日 $TaskTime ± 60 分鐘，SYSTEM）"

if ($RunNow) { Start-ScheduledTask -TaskName $TaskName; Write-CfLog -Message '已觸發立即執行一次，請看 C:\ProgramData\certflow\logs' }
