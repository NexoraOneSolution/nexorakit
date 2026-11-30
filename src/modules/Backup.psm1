<#
.SYNOPSIS
    NexoraKit User Files, Settings Backup & PC Migration Module.
.DESCRIPTION
    Creates and restores verified migration packs containing user folders
    (via robocopy), browser bookmarks, winget app list, drivers, wallpaper,
    and encrypted Wi-Fi profiles.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Get-UserShellFolders {
    [CmdletBinding()]
    param()

    return [ordered]@{
        'Desktop'   = [Environment]::GetFolderPath('Desktop')
        'Documents' = [Environment]::GetFolderPath('MyDocuments')
        'Downloads' = (Join-Path $env:USERPROFILE 'Downloads')
        'Pictures'  = [Environment]::GetFolderPath('MyPictures')
        'Videos'    = [Environment]::GetFolderPath('MyVideos')
        'Music'     = [Environment]::GetFolderPath('MyMusic')
    }
}

function Copy-WithRobocopyVerified {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    if (-not (Test-Path -LiteralPath $Source -PathType Container)) {
        return [PSCustomObject]@{ Success = $false; FileCount = 0; Bytes = [int64]0; Message = "Source missing: $Source" }
    }
    if (-not (Test-Path -LiteralPath $Destination)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }

    & robocopy.exe "$Source" "$Destination" /E /R:1 /W:1 /NP /NFL /NDL /NJH /NJS | Out-Null
    $rc = $LASTEXITCODE
    $ok = ($rc -lt 8)

    $destFiles = @(Get-ChildItem -LiteralPath $Destination -Recurse -File -Force -ErrorAction SilentlyContinue)
    $bytes = ($destFiles | Measure-Object -Property Length -Sum).Sum
    if ($null -eq $bytes) { $bytes = 0 }

    return [PSCustomObject]@{
        Success   = $ok
        FileCount = $destFiles.Count
        Bytes     = [int64]$bytes
        Message   = if ($ok) { "Copied $($destFiles.Count) file(s)" } else { "robocopy exited with code $rc" }
    }
}

function New-MigrationPack {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$DestinationRoot,
        [string[]]$Folders = @('Desktop', 'Documents', 'Downloads', 'Pictures'),
        [switch]$IncludeBookmarks,
        [switch]$IncludeAppsList,
        [switch]$IncludeDrivers,
        [switch]$IncludeWallpaper,
        [string]$WifiPassword,
        [hashtable]$CustomFolderMap
    )

    if (-not (Test-Path -LiteralPath $DestinationRoot)) {
        New-Item -ItemType Directory -Path $DestinationRoot -Force | Out-Null
    }

    $folderMap = if ($CustomFolderMap) { $CustomFolderMap } else { Get-UserShellFolders }
    $copiedFolders = New-Object System.Collections.ArrayList

    foreach ($fname in $Folders) {
        if ($folderMap.Contains($fname) -or $folderMap.ContainsKey($fname)) {
            $src  = $folderMap[$fname]
            $dest = Join-Path -Path $DestinationRoot -ChildPath "files\$fname"
            $res  = Copy-WithRobocopyVerified -Source $src -Destination $dest
            [void]$copiedFolders.Add([PSCustomObject]@{
                Name      = $fname
                Source    = $src
                Dest      = "files\$fname"
                Success   = $res.Success
                FileCount = $res.FileCount
                Bytes     = $res.Bytes
            })
        }
    }

    # Browser bookmarks
    $bookmarksSaved = @()
    if ($IncludeBookmarks) {
        $bmDir = Join-Path -Path $DestinationRoot -ChildPath 'bookmarks'
        New-Item -ItemType Directory -Path $bmDir -Force | Out-Null
        $chromeBm = "$env:LocalAppData\Google\Chrome\User Data\Default\Bookmarks"
        $edgeBm   = "$env:LocalAppData\Microsoft\Edge\User Data\Default\Bookmarks"
        if (Test-Path -LiteralPath $chromeBm) { Copy-Item -LiteralPath $chromeBm -Destination (Join-Path $bmDir 'chrome-bookmarks.json') -Force; $bookmarksSaved += 'Chrome' }
        if (Test-Path -LiteralPath $edgeBm)   { Copy-Item -LiteralPath $edgeBm   -Destination (Join-Path $bmDir 'edge-bookmarks.json')   -Force; $bookmarksSaved += 'Edge' }
    }

    # Installed apps (winget export)
    $appsExported = $false
    if ($IncludeAppsList -and (Get-Command 'winget.exe' -ErrorAction SilentlyContinue)) {
        $appsFile = Join-Path -Path $DestinationRoot -ChildPath 'apps-export.json'
        [void](Invoke-NativeTool winget.exe @('export', '-o', $appsFile, '--accept-source-agreements'))
        $appsExported = (Test-Path -LiteralPath $appsFile)
    }

    # Wallpaper
    $wallpaperSaved = $false
    if ($IncludeWallpaper) {
        try {
            $wp = (Get-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WallPaper' -ErrorAction Stop).WallPaper
            if ($wp -and (Test-Path -LiteralPath $wp -PathType Leaf)) {
                $wpDir = Join-Path -Path $DestinationRoot -ChildPath 'wallpaper'
                New-Item -ItemType Directory -Path $wpDir -Force | Out-Null
                Copy-Item -LiteralPath $wp -Destination (Join-Path $wpDir (Split-Path -Leaf $wp)) -Force
                $wallpaperSaved = $true
            }
        } catch { Write-Verbose 'Wallpaper export skipped' }
    }

    # System & Battery Reports
    $reportMod = Join-Path -Path $PSScriptRoot -ChildPath 'Report.psm1'
    if (Test-Path -LiteralPath $reportMod) {
        Import-Module $reportMod -Force
        $repDir = Join-Path -Path $DestinationRoot -ChildPath 'reports'
        New-Item -ItemType Directory -Path $repDir -Force | Out-Null
        [void](Export-SystemReportHtml -OutputPath (Join-Path $repDir 'system-report.html'))
        [void](Export-BatteryReportHtml -OutputPath (Join-Path $repDir 'battery-report.html'))
    }

    # Drivers
    $driversSaved = $false
    if ($IncludeDrivers) {
        $drvDir = Join-Path -Path $DestinationRoot -ChildPath 'drivers'
        $dr = Export-DriversBackup -DestinationFolder $drvDir
        $driversSaved = $dr.Success
    }

    # Encrypted Wi-Fi
    $wifiSaved = $false
    if ($WifiPassword) {
        $wifiOut = Join-Path -Path $DestinationRoot -ChildPath 'wifi\wifi-profiles.nxkwifi'
        $wr = Export-WifiProfilesEncrypted -OutputFile $wifiOut -Password $WifiPassword
        $wifiSaved = $wr.Success
    }

    $manifest = [PSCustomObject]@{
        CreatedAt      = (Get-Date).ToString('o')
        SourcePC       = $env:COMPUTERNAME
        SourceUser     = $env:USERNAME
        Folders        = @($copiedFolders)
        Bookmarks      = $bookmarksSaved
        AppsExported   = $appsExported
        WallpaperSaved = $wallpaperSaved
        DriversSaved   = $driversSaved
        WifiSaved      = $wifiSaved
    }

    $manifestPath = Join-Path -Path $DestinationRoot -ChildPath 'migration-manifest.json'
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

    return [PSCustomObject]@{
        Success      = $true
        ManifestPath = $manifestPath
        Manifest     = $manifest
        Message      = "Migration pack created at $DestinationRoot"
    }
}

function Restore-MigrationPack {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$PackRoot,
        [string]$WifiPassword,
        [switch]$RestoreApps,
        [switch]$RestoreDrivers,
        [hashtable]$CustomTargetMap
    )

    $manifestPath = Join-Path -Path $PackRoot -ChildPath 'migration-manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        return [PSCustomObject]@{ Success = $false; Message = "migration-manifest.json not found in $PackRoot" }
    }

    $manifest  = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $targetMap = if ($CustomTargetMap) { $CustomTargetMap } else { Get-UserShellFolders }
    $restoredCount = 0

    foreach ($f in $manifest.Folders) {
        $src = Join-Path -Path $PackRoot -ChildPath $f.Dest
        if ((Test-Path -LiteralPath $src) -and ($targetMap.Contains($f.Name) -or $targetMap.ContainsKey($f.Name))) {
            $dst = $targetMap[$f.Name]
            $r = Copy-WithRobocopyVerified -Source $src -Destination $dst
            if ($r.Success) { $restoredCount++ }
        }
    }

    # Bookmarks
    $bmDir = Join-Path -Path $PackRoot -ChildPath 'bookmarks'
    if (Test-Path -LiteralPath $bmDir) {
        $cSrc = Join-Path $bmDir 'chrome-bookmarks.json'
        $eSrc = Join-Path $bmDir 'edge-bookmarks.json'
        if (Test-Path -LiteralPath $cSrc) {
            $cDst = "$env:LocalAppData\Google\Chrome\User Data\Default"
            if (Test-Path -LiteralPath $cDst) { Copy-Item -LiteralPath $cSrc -Destination (Join-Path $cDst 'Bookmarks') -Force }
        }
        if (Test-Path -LiteralPath $eSrc) {
            $eDst = "$env:LocalAppData\Microsoft\Edge\User Data\Default"
            if (Test-Path -LiteralPath $eDst) { Copy-Item -LiteralPath $eSrc -Destination (Join-Path $eDst 'Bookmarks') -Force }
        }
    }

    # Drivers
    if ($RestoreDrivers -and $manifest.DriversSaved) {
        $drvDir = Join-Path -Path $PackRoot -ChildPath 'drivers'
        if (Test-Path -LiteralPath $drvDir) { [void](Import-DriversRestore -SourceFolder $drvDir) }
    }

    # Wi-Fi
    if ($WifiPassword -and $manifest.WifiSaved) {
        $wifiFile = Join-Path -Path $PackRoot -ChildPath 'wifi\wifi-profiles.nxkwifi'
        if (Test-Path -LiteralPath $wifiFile) { [void](Import-WifiProfilesEncrypted -BackupFile $wifiFile -Password $WifiPassword) }
    }

    # Wallpaper
    if ($manifest.WallpaperSaved) {
        $wpDir = Join-Path -Path $PackRoot -ChildPath 'wallpaper'
        $wpFile = Get-ChildItem -LiteralPath $wpDir -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($wpFile) {
            $localWpDir = Join-Path -Path $env:LocalAppData -ChildPath 'NexoraKit\wallpaper'
            if (-not (Test-Path -LiteralPath $localWpDir)) { New-Item -ItemType Directory -Path $localWpDir -Force | Out-Null }
            $dstWp = Join-Path -Path $localWpDir -ChildPath $wpFile.Name
            Copy-Item -LiteralPath $wpFile.FullName -Destination $dstWp -Force
            Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WallPaper' -Value $dstWp -ErrorAction SilentlyContinue
        }
    }

    # Apps
    if ($RestoreApps -and $manifest.AppsExported -and (Get-Command 'winget.exe' -ErrorAction SilentlyContinue)) {
        $appsFile = Join-Path -Path $PackRoot -ChildPath 'apps-export.json'
        if (Test-Path -LiteralPath $appsFile) {
            [void](Invoke-NativeTool winget.exe @('import', '-i', $appsFile, '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'))
        }
    }

    return [PSCustomObject]@{
        Success         = $true
        FoldersRestored = $restoredCount
        Message         = "Restored $restoredCount folder(s) from migration pack."
    }
}

Export-ModuleMember -Function @(
    'Get-UserShellFolders',
    'Copy-WithRobocopyVerified',
    'New-MigrationPack',
    'Restore-MigrationPack'
)
