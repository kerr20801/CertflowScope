<#
.SYNOPSIS
  每台 IIS 的代理：看共用資料夾有沒有已發布的新憑證，有就匯入並把用舊憑證的 HTTPS 綁定換成新的。
.DESCRIPTION
  由工作排程器以 SYSTEM 執行（Install-Agent.ps1 會建立）。流程：
    1. 讀 <SharePath>\<Channel>\<CertId>\manifest.json（沒有就回報 no-release 並結束）
    2. 指紋已在本機憑證庫、且相關綁定都已使用它 → up-to-date
    3. 否則複製 PFX 到本機暫存、驗證指紋與有效期、匯入 LocalMachine 憑證庫
    4. 找出「使用舊憑證、且名稱與新憑證重疊」的 HTTPS 綁定，逐一換成新憑證
       任何一個失敗 → 全部綁回舊憑證（回滾），回報 failed
    5. （選用）清除已不被任何綁定使用的舊憑證
    6. 把結果寫到 <SharePath>\status\<主機>.<CertId>.json 與本機事件記錄
  -DryRun 只列出會做什麼，不匯入、不改綁定。
.NOTES
  Copyright (c) 2026 Kerr (kerr20801) - MIT License
  相容 Windows PowerShell 5.1。換綁定使用 WebAdministration 模組的 AddSslCertificate。
  請先在測試主機驗證，再大量部署（見 docs/iis-agent.md）。
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'agent.psd1'),
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CertFlow.Common.ps1')

function Test-CfNameOverlap {
    param($A, $B)
    $na = @($A.DnsNameList | ForEach-Object { $_.Unicode.ToLower() })
    $nb = @($B.DnsNameList | ForEach-Object { $_.Unicode.ToLower() })
    foreach ($n in $na) { if ($nb -contains $n) { return $true } }
    return $false
}

function Get-CfHttpsBindings {
    param([string[]]$Sites)
    $all = @(Get-WebBinding -Protocol https)
    if ($Sites -and $Sites.Count -gt 0) {
        # Get-WebBinding 回傳的物件有 ItemXPath，內含站台名稱
        $all = @($all | Where-Object {
            $xp = $_.ItemXPath
            foreach ($s in $Sites) { if ($xp -like "*@name='$s'*") { return $true } }
            return $false
        })
    }
    return $all
}

$cfg = $null
$certId = ''
$sharePath = ''
try {
    Write-CfLog -Message (Get-CfCredit)
    $cfg = Get-CfConfig -Path $ConfigPath
    $sharePath = $cfg.SharePath
    $certId = $cfg.CertId
    $channel = if ($cfg.ContainsKey('Channel') -and $cfg.Channel) { $cfg.Channel } else { 'released' }
    $store = if ($cfg.ContainsKey('StoreName') -and $cfg.StoreName) { $cfg.StoreName } else { 'My' }
    $sites = if ($cfg.ContainsKey('Sites')) { @($cfg.Sites) } else { @() }
    $removeOld = ($cfg.ContainsKey('RemoveOldCerts') -and $cfg.RemoveOldCerts)

    if (-not (Test-CfId $certId)) { throw "CertId 格式不正確：$certId" }
    if (@('released','released-canary') -notcontains $channel) { throw "Channel 只能是 released 或 released-canary" }

    $releaseDir = Join-Path $sharePath "$channel\$certId"
    $m = Read-CfManifest -Dir $releaseDir
    if ($null -eq $m) {
        Write-CfLog -Message "$channel\$certId 沒有已發布的憑證，不動作"
        Write-CfStatus -SharePath $sharePath -CertId $certId -State 'no-release' -Message '尚無已發布的憑證'
        exit 0
    }
    if (-not (Test-CfThumbprint $m.thumbprint)) { throw 'manifest 的指紋格式不正確' }
    $newTp = $m.thumbprint.ToUpper()
    $notAfter = $m.notAfter

    Import-Module WebAdministration -ErrorAction Stop

    # ── 本機是否已有這張憑證 ──
    $installed = Get-ChildItem -Path "Cert:\LocalMachine\$store" | Where-Object { $_.Thumbprint -eq $newTp } | Select-Object -First 1

    # ── 匯入（沒有才匯）──
    if ($null -eq $installed) {
        if ($DryRun) {
            Write-CfLog -Message "[DryRun] 會匯入憑證 $newTp 到 LocalMachine\$store"
        } else {
            $tmpDir = Join-Path $env:ProgramData ("certflow\tmp\{0}" -f ([guid]::NewGuid().ToString('N')))
            New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
            try {
                $pfx = Join-Path $tmpDir 'cert.pfx'
                Copy-Item -Path (Join-Path $releaseDir "$certId.pfx") -Destination $pfx -Force
                $secure = ConvertTo-CfSecureString -Path (Join-Path $releaseDir 'pfx.pass')
                # 先載入驗證：指紋要與 manifest 一致、不能過期
                $probe = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($pfx, $secure)
                try {
                    if ($probe.Thumbprint.ToUpper() -ne $newTp) { throw 'PFX 內的憑證指紋與 manifest 不符，拒絕匯入' }
                    if ($probe.NotAfter -lt (Get-Date).AddDays(1)) { throw 'PFX 內的憑證已過期或即將過期，拒絕匯入' }
                    if (-not $probe.HasPrivateKey) { throw 'PFX 沒有私鑰，拒絕匯入' }
                } finally { $probe.Dispose() }
                Import-PfxCertificate -FilePath $pfx -CertStoreLocation "Cert:\LocalMachine\$store" -Password $secure | Out-Null
                Write-CfLog -Message "已匯入憑證 $newTp 到 LocalMachine\$store"
            } finally {
                Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
            }
            $installed = Get-ChildItem -Path "Cert:\LocalMachine\$store" | Where-Object { $_.Thumbprint -eq $newTp } | Select-Object -First 1
            if ($null -eq $installed) { throw '匯入後在憑證庫找不到新憑證' }
        }
    }

    # ── 找出要換的綁定 ──
    $newCert = $installed
    $targets = @()
    foreach ($b in (Get-CfHttpsBindings -Sites $sites)) {
        $oldTp = $b.certificateHash
        if (-not $oldTp) { continue }
        if ($oldTp.ToUpper() -eq $newTp) { continue }
        $oldStore = if ($b.certificateStoreName) { $b.certificateStoreName } else { 'My' }
        $oldCert = Get-Item -Path "Cert:\LocalMachine\$oldStore\$oldTp" -ErrorAction SilentlyContinue
        if ($null -eq $oldCert) { Write-CfLog -Level WARN -Message "綁定 $($b.bindingInformation) 指向不存在的憑證 $oldTp，略過"; continue }
        $overlap = $false
        if ($null -ne $newCert) { $overlap = Test-CfNameOverlap -A $oldCert -B $newCert }
        else { foreach ($n in @($m.dnsNames)) { if (@($oldCert.DnsNameList | ForEach-Object { $_.Unicode.ToLower() }) -contains $n.ToLower()) { $overlap = $true } } }
        if ($overlap) { $targets += [pscustomobject]@{ Binding = $b; OldThumbprint = $oldTp; OldStore = $oldStore } }
    }

    if ($targets.Count -eq 0) {
        Write-CfLog -Message '沒有需要更換的綁定（已是最新，或這台沒有使用此憑證名稱的 HTTPS 綁定）'
        Write-CfStatus -SharePath $sharePath -CertId $certId -State 'up-to-date' -Thumbprint $newTp -NotAfter $notAfter -Message '無需更換'
        exit 0
    }

    if ($DryRun) {
        foreach ($t in $targets) { Write-CfLog -Message "[DryRun] 會把綁定 $($t.Binding.bindingInformation) 由 $($t.OldThumbprint) 換成 $newTp" }
        exit 0
    }

    # ── 換綁定，任何失敗就回滾 ──
    $changed = @()
    try {
        foreach ($t in $targets) {
            $t.Binding.AddSslCertificate($newTp, $store)
            $changed += $t
            Write-CfLog -Message "綁定 $($t.Binding.bindingInformation)：$($t.OldThumbprint) → $newTp"
        }
        # 驗證：重新讀取，確認真的是新指紋
        foreach ($t in $targets) {
            $re = Get-WebBinding -Protocol https | Where-Object { $_.bindingInformation -eq $t.Binding.bindingInformation -and $_.ItemXPath -eq $t.Binding.ItemXPath } | Select-Object -First 1
            if ($null -eq $re -or $re.certificateHash.ToUpper() -ne $newTp) { throw "驗證失敗：綁定 $($t.Binding.bindingInformation) 沒有換成新憑證" }
        }
    } catch {
        $err = $_.Exception.Message
        Write-CfLog -Level ERROR -Message "換綁定失敗，開始回滾：$err"
        foreach ($c in $changed) {
            try { $c.Binding.AddSslCertificate($c.OldThumbprint, $c.OldStore); Write-CfLog -Message "已回滾 $($c.Binding.bindingInformation)" }
            catch { Write-CfLog -Level ERROR -Message "回滾失敗 $($c.Binding.bindingInformation)：$($_.Exception.Message)" }
        }
        throw "換綁定失敗（已嘗試回滾）：$err"
    }

    # ── 清除不再使用的舊憑證（選用，保守：只清名稱重疊、較舊、且沒有任何綁定在用的）──
    if ($removeOld) {
        $inUse = @(Get-WebBinding -Protocol https | ForEach-Object { $_.certificateHash.ToUpper() })
        foreach ($c in (Get-ChildItem -Path "Cert:\LocalMachine\$store")) {
            if ($c.Thumbprint -eq $newTp) { continue }
            if ($inUse -contains $c.Thumbprint.ToUpper()) { continue }
            if (-not (Test-CfNameOverlap -A $c -B $newCert)) { continue }
            if ($c.NotBefore -ge $newCert.NotBefore) { continue }
            try { Remove-Item -Path "Cert:\LocalMachine\$store\$($c.Thumbprint)" -DeleteKey -ErrorAction Stop; Write-CfLog -Message "已清除舊憑證 $($c.Thumbprint)" }
            catch { Write-CfLog -Level WARN -Message "清除舊憑證失敗 $($c.Thumbprint)：$($_.Exception.Message)" }
        }
    }

    Write-CfStatus -SharePath $sharePath -CertId $certId -State 'updated' -Thumbprint $newTp -NotAfter $notAfter -BindingsChanged $targets.Count -Message "已更換 $($targets.Count) 個綁定"
    Write-CfLog -Message "完成：更換 $($targets.Count) 個綁定"
    exit 0
}
catch {
    $msg = $_.Exception.Message
    Write-CfLog -Level ERROR -Message "失敗：$msg"
    if ($sharePath -and $certId) { Write-CfStatus -SharePath $sharePath -CertId $certId -State 'failed' -Message $msg }
    exit 1
}
