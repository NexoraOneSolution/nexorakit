<#
.SYNOPSIS
    NexoraKit Extended Utilities Module.
.DESCRIPTION
    Provides App Uninstaller with leftover scan, Disk Analyzer (Recycle Bin only),
    DNS Switcher, Cloudflare Speed Test, Hosts viewer, Windows Update pause/resume,
    reversible Explorer/Taskbar tweaks, and Scheduled Weekly Maintenance.
#>

function Get-InstalledAppLeftovers {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$AppName
    )

    $found = New-Object System.Collections.ArrayList
    $roots = @(
        $env:LocalAppData,
        $env:AppData,
        $env:ProgramData
    )
    foreach ($r in $roots) {
        if ($r -and (Test-Path -LiteralPath $r)) {
            Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -like "*$AppName*"
            } | ForEach-Object {
                [void]$found.Add($_.FullName)
            }
        }
    }
    return @($found)
}

function Get-DiskUsageAnalysis {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [int]$TopCount = 10,
        [int64]$MinLargeFileBytes = 52428800
    )

    if (-not (Test-Path -LiteralPath $TargetPath -PathType Container)) {
        throw "Path not found: $TargetPath"
    }

    $folders = New-Object System.Collections.ArrayList
    Get-ChildItem -LiteralPath $TargetPath -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $sum = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        $bytes = if ($sum) { [int64]$sum } else { [int64]0 }
        [void]$folders.Add([PSCustomObject]@{
            Path   = $_.FullName
            SizeMB = [math]::Round($bytes / 1MB, 2)
        })
    }

    $allFiles = @(Get-ChildItem -LiteralPath $TargetPath -Recurse -File -Force -ErrorAction SilentlyContinue)
    $largeFiles = @($allFiles | Where-Object { $_.Length -ge $MinLargeFileBytes } | Sort-Object Length -Descending | Select-Object -First $TopCount | ForEach-Object {
        [PSCustomObject]@{ Path = $_.FullName; SizeMB = [math]::Round($_.Length / 1MB, 2) }
    })

    # Duplicate check grouped by size first, then SHA256
    $dupes = New-Object System.Collections.ArrayList
    $bySize = $allFiles | Where-Object { $_.Length -gt 0 } | Group-Object Length | Where-Object { $_.Count -gt 1 }
    foreach ($grp in $bySize) {
        $hashes = @{}
        foreach ($f in $grp.Group) {
            try {
                $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                if (-not $hashes.ContainsKey($h)) { $hashes[$h] = New-Object System.Collections.ArrayList }
                [void]$hashes[$h].Add($f.FullName)
            } catch { Write-Verbose "Skip unreadable file $($f.FullName)" }
        }
        foreach ($k in $hashes.Keys) {
            if ($hashes[$k].Count -gt 1) {
                [void]$dupes.Add([PSCustomObject]@{ Hash = $k; Files = @($hashes[$k]); SizeBytes = [int64]$grp.Name })
            }
        }
    }

    return [PSCustomObject]@{
        TopFolders     = @($folders | Sort-Object SizeMB -Descending | Select-Object -First $TopCount)
        LargeFiles     = $largeFiles
        DuplicateSets  = @($dupes)
    }
}

function Move-FileToRecycleBin {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$FilePath)

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return [PSCustomObject]@{ Success = $false; Message = 'File not found' }
    }
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($FilePath, 'OnlyErrorDialogs', 'SendToRecycleBin')
    return [PSCustomObject]@{ Success = $true; Message = "Sent to Recycle Bin: $FilePath" }
}

function Set-DnsPreset {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Automatic', 'Cloudflare', 'Google', 'Quad9', 'AdGuard')]
        [string]$Preset
    )

    $dnsMap = @{
        'Cloudflare' = @('1.1.1.1', '1.0.0.1')
        'Google'     = @('8.8.8.8', '8.8.4.4')
        'Quad9'      = @('9.9.9.9', '149.112.112.112')
        'AdGuard'    = @('94.140.14.14', '94.140.15.15')
    }

    $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
    foreach ($a in $adapters) {
        if ($Preset -eq 'Automatic') {
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses
        } else {
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $dnsMap[$Preset]
        }
    }
    return [PSCustomObject]@{ Success = $true; Preset = $Preset; Message = "DNS set to $Preset on $($adapters.Count) active adapter(s)." }
}

function Test-CloudflareSpeed {
    [CmdletBinding()]
    param([int]$Bytes = 5000000)

    $tmp = Join-Path $env:TEMP 'nexora-speedtest.bin'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri "https://speed.cloudflare.com/__down?bytes=$Bytes" -OutFile $tmp -UseBasicParsing -TimeoutSec 20
        $sw.Stop()
        $mbps = [math]::Round((($Bytes * 8) / $sw.Elapsed.TotalSeconds) / 1000000, 2)
        return [PSCustomObject]@{ Success = $true; DownloadMbps = $mbps; DurationSec = [math]::Round($sw.Elapsed.TotalSeconds, 2) }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

function Get-HostsFileContent {
    [CmdletBinding()]
    param()
    $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (Test-Path -LiteralPath $hostsPath) { return (Get-Content -LiteralPath $hostsPath -Raw) }
    return ''
}

function Set-WindowsUpdatePause {
    [CmdletBinding()]
    param([int]$Days = 7)

    $uxPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    if (-not (Test-Path -LiteralPath $uxPath)) { New-Item -Path $uxPath -Force | Out-Null }
    $until = (Get-Date).ToUniversalTime().AddDays($Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
    Set-ItemProperty -LiteralPath $uxPath -Name 'PauseUpdatesExpiryTime' -Value $until -Type String
    return [PSCustomObject]@{ Success = $true; PausedUntil = $until }
}

function Resume-WindowsUpdates {
    [CmdletBinding()]
    param()
    $uxPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    if (Test-Path -LiteralPath $uxPath) {
        Remove-ItemProperty -LiteralPath $uxPath -Name 'PauseUpdatesExpiryTime' -ErrorAction SilentlyContinue
    }
    return [PSCustomObject]@{ Success = $true; Message = 'Windows Updates resumed.' }
}

function Get-ExplorerTweaksCatalog {
    [CmdletBinding()]
    param()

    return @(
        [PSCustomObject]@{
            id = 'show-file-extensions'; name = 'Show File Extensions'; category = 'Explorer'
            description = 'Shows known file extensions in Windows Explorer.'
            changes = @([PSCustomObject]@{ path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; name = 'HideFileExt'; type = 'DWord'; value = 0 })
        },
        [PSCustomObject]@{
            id = 'show-hidden-files'; name = 'Show Hidden Files'; category = 'Explorer'
            description = 'Shows hidden files and folders in Windows Explorer.'
            changes = @([PSCustomObject]@{ path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; name = 'Hidden'; type = 'DWord'; value = 1 })
        },
        [PSCustomObject]@{
            id = 'win11-classic-context-menu'; name = 'Classic Windows 11 Right-Click Menu'; category = 'Explorer'
            description = 'Restores full classic context menu on Windows 11.'
            changes = @([PSCustomObject]@{ path = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'; name = '(default)'; type = 'String'; value = '' })
        },
        [PSCustomObject]@{
            id = 'taskbar-align-left'; name = 'Align Taskbar Left (Win11)'; category = 'Explorer'
            description = 'Aligns Windows 11 taskbar icons to the left.'
            changes = @([PSCustomObject]@{ path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; name = 'TaskbarAl'; type = 'DWord'; value = 0 })
        }
    )
}

function Register-WeeklyMaintenanceTask {
    [CmdletBinding()]
    param(
        [string]$InstallDir = (Join-Path $env:ProgramFiles 'NexoraKit'),
        [string]$DayOfWeek = 'Sunday',
        [string]$Time = '03:00'
    )

    $mainPs = Join-Path -Path $InstallDir -ChildPath 'src\Main.ps1'
    if (-not (Test-Path -LiteralPath $mainPs -PathType Leaf)) {
        return [PSCustomObject]@{ Success = $false; Message = 'NexoraKit must be installed on this PC (%ProgramFiles%\NexoraKit) before scheduling weekly maintenance.' }
    }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$mainPs`" -Action cleanup -Silent"
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $Time
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName 'NexoraKit Weekly Maintenance' -Action $action -Trigger $trigger -Principal $principal -Description 'Weekly cleanup and health check by NexoraKit' -Force | Out-Null
    return [PSCustomObject]@{ Success = $true; Message = "Registered weekly maintenance every $DayOfWeek at $Time." }
}

Export-ModuleMember -Function @(
    'Get-InstalledAppLeftovers',
    'Get-DiskUsageAnalysis',
    'Move-FileToRecycleBin',
    'Set-DnsPreset',
    'Test-CloudflareSpeed',
    'Get-HostsFileContent',
    'Set-WindowsUpdatePause',
    'Resume-WindowsUpdates',
    'Get-ExplorerTweaksCatalog',
    'Register-WeeklyMaintenanceTask'
)
