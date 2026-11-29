<#
.SYNOPSIS
    NexoraKit System Info & Branded HTML Report Module.
.DESCRIPTION
    Gathers CPU, RAM, GPU, motherboard, BIOS, disk SMART health, battery status,
    installed apps count, and Windows license status, and exports a branded HTML
    report for NexoraOne Solution technicians.
#>

function Get-SystemHardwareReport {
    [CmdletBinding()]
    param(
        [string]$TechnicianName = 'NexoraOne Technician'
    )

    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    $os   = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cpu  = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction SilentlyContinue | Select-Object -First 1
    $bb   = Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction SilentlyContinue | Select-Object -First 1
    $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)

    $ramGB = if ($cs -and $cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }

    $disks = New-Object System.Collections.ArrayList
    try {
        $phys = Get-PhysicalDisk -ErrorAction Stop
        foreach ($d in $phys) {
            $tempC = 'N/A'
            try {
                $rel = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
                if ($rel -and $rel.Temperature) { $tempC = "$($rel.Temperature) C" }
            } catch { }
            [void]$disks.Add([PSCustomObject]@{
                Name        = $d.FriendlyName
                MediaType   = $d.MediaType
                SizeGB      = [math]::Round($d.Size / 1GB, 1)
                Health      = $d.HealthStatus
                Temperature = $tempC
            })
        }
    } catch {
        # Fallback if Storage module unavailable
    }

    $batteryStatus = 'No battery detected (Desktop/Server)'
    $bat = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bat) {
        $batteryStatus = "$($bat.EstimatedChargeRemaining)% (Status: $($bat.BatteryStatus))"
    }

    $licStatus = 'Unknown'
    try {
        $lic = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($lic) {
            $licStatus = if ($lic.LicenseStatus -eq 1) { "Activated (Key ending $($lic.PartialProductKey))" } else { "Status $($lic.LicenseStatus)" }
        }
    } catch { }

    return [PSCustomObject]@{
        GeneratedAt    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        TechnicianName = $TechnicianName
        ComputerName   = $env:COMPUTERNAME
        Manufacturer   = if ($cs) { $cs.Manufacturer } else { 'Unknown' }
        Model          = if ($cs) { $cs.Model } else { 'Unknown' }
        OS             = if ($os) { "$($os.Caption) (Build $($os.BuildNumber))" } else { 'Unknown' }
        CPU            = if ($cpu) { $cpu.Name.Trim() } else { 'Unknown' }
        RAM_GB         = $ramGB
        GPU            = if ($gpus.Count -gt 0) { ($gpus -join ', ') } else { 'Unknown' }
        Motherboard    = if ($bb) { "$($bb.Manufacturer) $($bb.Product)" } else { 'Unknown' }
        BIOS           = if ($bios) { "$($bios.SMBIOSBIOSVersion) ($($bios.ReleaseDate))" } else { 'Unknown' }
        Battery        = $batteryStatus
        LicenseStatus  = $licStatus
        Disks          = @($disks)
    }
}

function Export-BatteryReportHtml {
    [CmdletBinding()]
    param([string]$OutputPath)

    if (-not $OutputPath) {
        $OutputPath = Join-Path -Path $env:TEMP -ChildPath 'NexoraKit\battery-report.html'
    }
    $parent = Split-Path -Parent $OutputPath
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }

    & powercfg.exe /batteryreport /output $OutputPath 2>&1 | Out-Null
    return [PSCustomObject]@{
        Success = (Test-Path -LiteralPath $OutputPath)
        Path    = $OutputPath
    }
}

function Export-SystemReportHtml {
    [CmdletBinding()]
    param(
        [string]$OutputPath,
        [string]$TechnicianName = 'NexoraOne Technician'
    )

    if (-not $OutputPath) {
        $OutputPath = Join-Path -Path ([Environment]::GetFolderPath('Desktop')) -ChildPath ("NexoraKit-Report-{0}-{1}.html" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    $parent = Split-Path -Parent $OutputPath
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $r = Get-SystemHardwareReport -TechnicianName $TechnicianName

    $diskRows = ''
    foreach ($d in $r.Disks) {
        $badge = if ($d.Health -eq 'Healthy') { 'ok' } else { 'warn' }
        $diskRows += "<tr><td>$([System.Net.WebUtility]::HtmlEncode($d.Name))</td><td>$($d.MediaType)</td><td>$($d.SizeGB) GB</td><td><span class='badge $badge'>$($d.Health)</span></td><td>$($d.Temperature)</td></tr>`n"
    }
    if (-not $diskRows) {
        $diskRows = "<tr><td colspan='5'>No physical disk SMART data available.</td></tr>"
    }

    $html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>NexoraKit System Report - $($r.ComputerName)</title>
<style>
  body { font-family: 'Segoe UI', system-ui, sans-serif; background: #0f172a; color: #e2e8f0; margin: 0; padding: 32px; }
  .container { max-width: 960px; margin: 0 auto; background: #1e293b; border-radius: 12px; padding: 28px 32px; box-shadow: 0 10px 30px rgba(0,0,0,0.4); }
  .header { display: flex; justify-content: space-between; align-items: center; border-bottom: 2px solid #334155; padding-bottom: 16px; margin-bottom: 24px; }
  .brand { font-size: 24px; font-weight: 700; color: #38bdf8; }
  .sub { font-size: 13px; color: #94a3b8; }
  h2 { color: #f8fafc; font-size: 16px; margin: 24px 0 12px; border-left: 4px solid #38bdf8; padding-left: 10px; }
  table { width: 100%; border-collapse: collapse; margin-top: 8px; }
  th, td { text-align: left; padding: 10px 12px; border-bottom: 1px solid #334155; font-size: 14px; }
  th { color: #94a3b8; font-weight: 600; width: 220px; }
  .badge { padding: 3px 10px; border-radius: 999px; font-size: 12px; font-weight: 600; }
  .badge.ok { background: #065f46; color: #6ee7b7; }
  .badge.warn { background: #78350f; color: #fcd34d; }
  .footer { margin-top: 28px; padding-top: 14px; border-top: 1px solid #334155; font-size: 12px; color: #94a3b8; display: flex; justify-content: space-between; }
</style>
</head>
<body>
<div class="container">
  <div class="header">
    <div>
      <div class="brand">NexoraKit System Report</div>
      <div class="sub">Prepared by NexoraOne Solution &bull; https://nexoraonesolution.com</div>
    </div>
    <div class="sub" style="text-align:right;">
      <div><strong>Technician:</strong> $([System.Net.WebUtility]::HtmlEncode($r.TechnicianName))</div>
      <div><strong>Generated:</strong> $($r.GeneratedAt)</div>
    </div>
  </div>

  <h2>Hardware &amp; OS Summary</h2>
  <table>
    <tr><th>Computer Name</th><td>$([System.Net.WebUtility]::HtmlEncode($r.ComputerName))</td></tr>
    <tr><th>System Model</th><td>$([System.Net.WebUtility]::HtmlEncode($r.Manufacturer)) $([System.Net.WebUtility]::HtmlEncode($r.Model))</td></tr>
    <tr><th>Operating System</th><td>$([System.Net.WebUtility]::HtmlEncode($r.OS))</td></tr>
    <tr><th>Processor (CPU)</th><td>$([System.Net.WebUtility]::HtmlEncode($r.CPU))</td></tr>
    <tr><th>Memory (RAM)</th><td>$($r.RAM_GB) GB</td></tr>
    <tr><th>Graphics (GPU)</th><td>$([System.Net.WebUtility]::HtmlEncode($r.GPU))</td></tr>
    <tr><th>Motherboard</th><td>$([System.Net.WebUtility]::HtmlEncode($r.Motherboard))</td></tr>
    <tr><th>BIOS</th><td>$([System.Net.WebUtility]::HtmlEncode($r.BIOS))</td></tr>
    <tr><th>Battery</th><td>$([System.Net.WebUtility]::HtmlEncode($r.Battery))</td></tr>
    <tr><th>Windows License</th><td>$([System.Net.WebUtility]::HtmlEncode($r.LicenseStatus))</td></tr>
  </table>

  <h2>Storage &amp; SMART Health</h2>
  <table>
    <thead><tr><th>Drive</th><th>Type</th><th>Size</th><th>Health</th><th>Temp</th></tr></thead>
    <tbody>
      $diskRows
    </tbody>
  </table>

  <div class="footer">
    <span>NexoraKit &mdash; One command. Every app. Clean PC.</span>
    <span>Official Support: https://nexoraonesolution.com</span>
  </div>
</div>
</body>
</html>
"@

    $html | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    return [PSCustomObject]@{
        Success = $true
        Path    = $OutputPath
        Report  = $r
    }
}

Export-ModuleMember -Function @(
    'Get-SystemHardwareReport',
    'Export-BatteryReportHtml',
    'Export-SystemReportHtml'
)
