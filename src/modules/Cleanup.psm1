<#
.SYNOPSIS
    NexoraKit System Cleanup Module.
.DESCRIPTION
    Safely cleans user/Windows temp files, Windows Update cache, closed browser
    caches (Chrome, Edge, Firefox), Recycle Bin, thumbnail cache, optional
    Prefetch, Delivery Optimization, and DISM component store, reporting space freed.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Get-DirectorySizeBytes {
    [CmdletBinding()]
    param([string]$Path)

    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return 0 }
    try {
        $sum = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return 0 }
        return [int64]$sum
    } catch {
        return 0
    }
}

function Clear-FolderContentsSafe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [string]$Filter = '*'
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{ FreedBytes = [int64]0; Status = 'Skipped'; Message = 'Path not found' }
    }

    $before = Get-DirectorySizeBytes -Path $Path
    Get-ChildItem -LiteralPath $Path -Filter $Filter -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
        } catch {
            # Ignore locked files currently in use
        }
    }
    $after = Get-DirectorySizeBytes -Path $Path
    $freed = [math]::Max(0, $before - $after)
    return [PSCustomObject]@{ FreedBytes = [int64]$freed; Status = 'OK'; Message = 'Cleaned' }
}

function Invoke-BrowserCacheCleanup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Chrome', 'Edge', 'Firefox')]
        [string]$Browser
    )

    $procMap = @{
        'Chrome'  = 'chrome'
        'Edge'    = 'msedge'
        'Firefox' = 'firefox'
    }
    $procName = $procMap[$Browser]
    if (Get-Process -Name $procName -ErrorAction SilentlyContinue) {
        return [PSCustomObject]@{
            Item    = "$Browser Cache"
            FreedMB = 0
            Status  = 'Skipped'
            Message = "$Browser is currently running. Close it first to clean cache."
        }
    }

    $totalFreed = [int64]0
    $paths = switch ($Browser) {
        'Chrome' { @("$env:LocalAppData\Google\Chrome\User Data\Default\Cache", "$env:LocalAppData\Google\Chrome\User Data\Default\Code Cache") }
        'Edge'   { @("$env:LocalAppData\Microsoft\Edge\User Data\Default\Cache", "$env:LocalAppData\Microsoft\Edge\User Data\Default\Code Cache") }
        'Firefox' {
            $ffRoot = "$env:LocalAppData\Mozilla\Firefox\Profiles"
            if (Test-Path -LiteralPath $ffRoot) {
                @(Get-ChildItem -LiteralPath $ffRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'cache2' })
            } else { @() }
        }
    }

    foreach ($p in $paths) {
        $res = Clear-FolderContentsSafe -Path $p
        $totalFreed += $res.FreedBytes
    }

    return [PSCustomObject]@{
        Item    = "$Browser Cache"
        FreedMB = [math]::Round($totalFreed / 1MB, 2)
        Status  = 'OK'
        Message = 'Cleaned'
    }
}

function Invoke-SystemCleanup {
    [CmdletBinding()]
    param(
        [switch]$IncludePrefetch,
        [switch]$IncludeDISM,
        [switch]$IncludeRecycleBin,
        [switch]$IncludeBrowsers,
        [string[]]$CustomTempPaths
    )

    $results = New-Object System.Collections.ArrayList

    if ($CustomTempPaths) {
        foreach ($tp in $CustomTempPaths) {
            $r = Clear-FolderContentsSafe -Path $tp
            [void]$results.Add([PSCustomObject]@{
                Item    = "Temp ($tp)"
                FreedMB = [math]::Round($r.FreedBytes / 1MB, 2)
                Status  = $r.Status
                Message = $r.Message
            })
        }
        return @($results)
    }

    # 1. User Temp
    $rUser = Clear-FolderContentsSafe -Path $env:TEMP
    [void]$results.Add([PSCustomObject]@{ Item = 'User Temp'; FreedMB = [math]::Round($rUser.FreedBytes / 1MB, 2); Status = $rUser.Status; Message = $rUser.Message })

    # 2. Windows Temp
    $rWin = Clear-FolderContentsSafe -Path (Join-Path $env:SystemRoot 'Temp')
    [void]$results.Add([PSCustomObject]@{ Item = 'Windows Temp'; FreedMB = [math]::Round($rWin.FreedBytes / 1MB, 2); Status = $rWin.Status; Message = $rWin.Message })

    # 3. Windows Update Cache
    $wuPath = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
    $rWU = Clear-FolderContentsSafe -Path $wuPath
    [void]$results.Add([PSCustomObject]@{ Item = 'Windows Update Cache'; FreedMB = [math]::Round($rWU.FreedBytes / 1MB, 2); Status = $rWU.Status; Message = $rWU.Message })

    # 4. Thumbnail Cache
    $thumbPath = Join-Path $env:LocalAppData 'Microsoft\Windows\Explorer'
    $rThumb = Clear-FolderContentsSafe -Path $thumbPath -Filter 'thumbcache_*.db'
    [void]$results.Add([PSCustomObject]@{ Item = 'Thumbnail Cache'; FreedMB = [math]::Round($rThumb.FreedBytes / 1MB, 2); Status = $rThumb.Status; Message = $rThumb.Message })

    # 5. Delivery Optimization
    $doPath = Join-Path $env:SystemRoot 'SoftwareDistribution\DeliveryOptimization'
    $rDO = Clear-FolderContentsSafe -Path $doPath
    [void]$results.Add([PSCustomObject]@{ Item = 'Delivery Optimization'; FreedMB = [math]::Round($rDO.FreedBytes / 1MB, 2); Status = $rDO.Status; Message = $rDO.Message })

    # 6. Optional Prefetch
    if ($IncludePrefetch) {
        $pfPath = Join-Path $env:SystemRoot 'Prefetch'
        $rPF = Clear-FolderContentsSafe -Path $pfPath
        [void]$results.Add([PSCustomObject]@{ Item = 'Prefetch'; FreedMB = [math]::Round($rPF.FreedBytes / 1MB, 2); Status = $rPF.Status; Message = $rPF.Message })
    }

    # 7. Optional Recycle Bin
    if ($IncludeRecycleBin) {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            [void]$results.Add([PSCustomObject]@{ Item = 'Recycle Bin'; FreedMB = 0; Status = 'OK'; Message = 'Emptied' })
        } catch {
            [void]$results.Add([PSCustomObject]@{ Item = 'Recycle Bin'; FreedMB = 0; Status = 'Skipped'; Message = $_.Exception.Message })
        }
    }

    # 8. Optional Browser Caches
    if ($IncludeBrowsers) {
        foreach ($b in @('Chrome', 'Edge', 'Firefox')) {
            [void]$results.Add((Invoke-BrowserCacheCleanup -Browser $b))
        }
    }

    # 9. Optional DISM Component Cleanup
    if ($IncludeDISM) {
        [void](Invoke-NativeTool dism.exe @('/Online', '/Cleanup-Image', '/StartComponentCleanup', '/Quiet'))
        [void]$results.Add([PSCustomObject]@{
            Item    = 'DISM Component Store'
            FreedMB = 0
            Status  = if ($LASTEXITCODE -eq 0) { 'OK' } else { 'Warn' }
            Message = "DISM exited with code $LASTEXITCODE"
        })
    }

    return @($results)
}

Export-ModuleMember -Function @(
    'Get-DirectorySizeBytes',
    'Clear-FolderContentsSafe',
    'Invoke-BrowserCacheCleanup',
    'Invoke-SystemCleanup'
)
