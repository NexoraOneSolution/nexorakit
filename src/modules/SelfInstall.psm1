<#
.SYNOPSIS
    NexoraKit Self-Install, Settings, Shortcuts, PATH & Auto-Update Module.
.DESCRIPTION
    Installs the NexoraKit command line to %ProgramFiles%\NexoraKit CLI, creates Start Menu
    and Desktop shortcuts, registers nexorakit.cmd on System PATH, adds an
    Installed Apps (HKLM Uninstall) entry, and handles SHA256-verified auto-updates.
#>

function Get-NexoraKitVersion {
    [CmdletBinding()]
    param([string]$RootPath)

    $base = if ($RootPath) { $RootPath } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
    $verFile = Join-Path -Path $base -ChildPath 'VERSION'
    if (Test-Path -LiteralPath $verFile) {
        return (Get-Content -LiteralPath $verFile -Raw).Trim()
    }
    return '1.0.0'
}

function Get-SettingsFilePath {
    [CmdletBinding()]
    param([string]$CustomPath)

    if ($CustomPath) { return $CustomPath }

    $dir = Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit'
    try {
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $t = Join-Path -Path $dir -ChildPath '.write'
        [IO.File]::WriteAllText($t, 'ok')
        Remove-Item -LiteralPath $t -Force -ErrorAction SilentlyContinue
        return (Join-Path -Path $dir -ChildPath 'settings.json')
    } catch {
        $fb = Join-Path -Path $env:TEMP -ChildPath 'NexoraKit'
        if (-not (Test-Path -LiteralPath $fb)) { New-Item -ItemType Directory -Path $fb -Force | Out-Null }
        return (Join-Path -Path $fb -ChildPath 'settings.json')
    }
}

function Get-NexoraKitSettings {
    [CmdletBinding()]
    param([string]$SettingsPath)

    $file = Get-SettingsFilePath -CustomPath $SettingsPath
    $defaults = [PSCustomObject]@{
        Theme           = 'Dark'
        AutoUpdateCheck = $true
        LastUpdateCheck = ''
        StartPage       = 'home'
        HiddenPages     = @()
    }

    if (-not (Test-Path -LiteralPath $file)) {
        return $defaults
    }

    try {
        $obj = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        return [PSCustomObject]@{
            Theme           = if ($obj.Theme) { $obj.Theme } else { 'Dark' }
            AutoUpdateCheck = if ($null -ne $obj.AutoUpdateCheck) { [bool]$obj.AutoUpdateCheck } else { $true }
            LastUpdateCheck = if ($obj.LastUpdateCheck) { $obj.LastUpdateCheck } else { '' }
            StartPage       = if ($obj.PSObject.Properties['StartPage'] -and $obj.StartPage) { $obj.StartPage } else { 'home' }
            HiddenPages     = if ($obj.PSObject.Properties['HiddenPages'] -and $null -ne $obj.HiddenPages) { @($obj.HiddenPages) } else { @() }
        }
    } catch {
        return $defaults
    }
}

function Save-NexoraKitSettings {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Settings,
        [string]$SettingsPath
    )

    $file = Get-SettingsFilePath -CustomPath $SettingsPath
    $parent = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $Settings | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file -Encoding UTF8
    return $file
}

# The command-line edition installs to its own folder. "%ProgramFiles%\NexoraKit" belongs to the
# desktop app (MSI/NSIS); sharing it made each uninstaller break the other.
$script:CliFolderName = 'NexoraKit CLI'
$script:CliUninstallKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NexoraKitCLI'
$script:CliShortcutName = 'NexoraKit Console.lnk'

function Get-CliInstallDir {
    [CmdletBinding()]
    param()
    return (Join-Path -Path $env:ProgramFiles -ChildPath $script:CliFolderName)
}

function Test-NexoraKitInstalled {
    [CmdletBinding()]
    param([string]$InstallDir = (Get-CliInstallDir))

    return (Test-Path -LiteralPath (Join-Path -Path $InstallDir -ChildPath 'src\Main.ps1'))
}

function Remove-LegacyCliInstall {
    <#
    .SYNOPSIS
        Removes a command-line install made by NexoraKit <= 1.2.0 inside "%ProgramFiles%\NexoraKit"
        WITHOUT touching the desktop app that lives in the same folder.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    $legacyDir = Join-Path -Path $env:ProgramFiles -ChildPath 'NexoraKit'
    $legacyKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NexoraKit'
    $removed = New-Object System.Collections.Generic.List[string]

    # Registry entry: only the script one (its UninstallString runs Uninstall.ps1).
    if (Test-Path -LiteralPath $legacyKey) {
        $u = (Get-ItemProperty -LiteralPath $legacyKey -ErrorAction SilentlyContinue).UninstallString
        if ($u -match 'Uninstall\.ps1' -and $PSCmdlet.ShouldProcess($legacyKey, 'Remove legacy uninstall entry')) {
            Remove-Item -LiteralPath $legacyKey -Recurse -Force; $removed.Add('Installed-apps entry')
        }
    }

    # Script files only. The desktop app keeps nexorakit.exe, engine\ and its own uninstall data.
    if (Test-Path -LiteralPath (Join-Path $legacyDir 'src\Main.ps1')) {
        foreach ($name in 'src', 'catalog', 'assets', 'bin', 'get.ps1', 'Start.cmd', 'Uninstall.ps1', 'VERSION', 'README.md', 'LICENSE') {
            $p = Join-Path $legacyDir $name
            if ((Test-Path -LiteralPath $p) -and $PSCmdlet.ShouldProcess($p, 'Remove legacy file')) {
                Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue; $removed.Add($name)
            }
        }
    }

    # PATH entry pointing at the old bin folder.
    $legacyBin = Join-Path $legacyDir 'bin'
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $parts = @($machinePath -split ';' | Where-Object { $_ })
    if (($parts -contains $legacyBin) -and $PSCmdlet.ShouldProcess($legacyBin, 'Remove from Machine PATH')) {
        [Environment]::SetEnvironmentVariable('Path', (($parts | Where-Object { $_ -ne $legacyBin }) -join ';'), 'Machine')
        $removed.Add('PATH entry')
    }

    # Shortcuts named NexoraKit that start PowerShell (the desktop app's shortcuts start nexorakit.exe).
    $shell = New-Object -ComObject WScript.Shell
    foreach ($lnk in @(
        (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'NexoraKit.lnk'),
        (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'NexoraKit.lnk')
    )) {
        if ((Test-Path -LiteralPath $lnk) -and ($shell.CreateShortcut($lnk).TargetPath -match 'powershell\.exe$') -and $PSCmdlet.ShouldProcess($lnk, 'Remove legacy shortcut')) {
            Remove-Item -LiteralPath $lnk -Force; $removed.Add([IO.Path]::GetFileName($lnk))
        }
    }

    return [PSCustomObject]@{ Success = $true; Removed = $removed.ToArray(); Message = if ($removed.Count) { "Removed old command-line install: $($removed -join ', ')" } else { 'No old command-line install found.' } }
}

function New-NexoraShortcut {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ShortcutPath,
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [Parameter(Mandatory = $true)][string]$Arguments,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [string]$IconLocation,
        [string]$Description = 'NexoraKit by NexoraOne Solution'
    )

    $parent = Split-Path -Parent $ShortcutPath
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }

    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($ShortcutPath)
    $sc.TargetPath       = $TargetPath
    $sc.Arguments        = $Arguments
    $sc.WorkingDirectory = $WorkingDirectory
    $sc.Description      = $Description
    if ($IconLocation -and (Test-Path -LiteralPath $IconLocation)) {
        $sc.IconLocation = "$IconLocation,0"
    }
    $sc.Save()
}

function Install-NexoraKitOnPC {
    [CmdletBinding()]
    param(
        [string]$SourceRoot,
        [string]$InstallDir = (Get-CliInstallDir),
        [switch]$CreateDesktopShortcut
    )

    [void](Remove-LegacyCliInstall)
    $src = if ($SourceRoot) { $SourceRoot } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
    $version = Get-NexoraKitVersion -RootPath $src

    if (-not (Test-Path -LiteralPath $InstallDir)) {
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    }

    # Copy core directories & files
    foreach ($dirName in @('src', 'catalog', 'assets')) {
        $from = Join-Path -Path $src -ChildPath $dirName
        $to   = Join-Path -Path $InstallDir -ChildPath $dirName
        if (Test-Path -LiteralPath $from) {
            if (Test-Path -LiteralPath $to) { Remove-Item -LiteralPath $to -Recurse -Force }
            Copy-Item -LiteralPath $from -Destination $to -Recurse -Force
        }
    }
    foreach ($fileName in @('VERSION', 'LICENSE', 'README.md', 'Start.cmd', 'Uninstall.ps1', 'get.ps1')) {
        $fromF = Join-Path -Path $src -ChildPath $fileName
        if (Test-Path -LiteralPath $fromF) {
            Copy-Item -LiteralPath $fromF -Destination (Join-Path $InstallDir $fileName) -Force
        }
    }

    # Create bin\nexorakit.cmd shim
    $binDir = Join-Path -Path $InstallDir -ChildPath 'bin'
    if (-not (Test-Path -LiteralPath $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }
    $shimPath = Join-Path -Path $binDir -ChildPath 'nexorakit.cmd'
    $shimContent = @"
@echo off
setlocal
if /i "%~1"=="update" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Import-Module '$InstallDir\src\modules\SelfInstall.psm1' -Force; Invoke-SelfUpdate"
    exit /b %errorlevel%
)
if /i "%~1"=="enroll" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$InstallDir\src\Main.ps1" -Action enroll -Code "%~2"
    exit /b %errorlevel%
)
if /i "%~1"=="unenroll" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Import-Module '$InstallDir\src\modules\CloudAgent.psm1' -Force; Disable-CloudEnrollment"
    exit /b %errorlevel%
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$InstallDir\src\Main.ps1" %*
endlocal
"@
    $shimContent | Set-Content -LiteralPath $shimPath -Encoding ASCII

    # Add binDir to Machine PATH
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $parts = @($machinePath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
    if ($parts -notcontains $binDir) {
        $newPath = ($parts + $binDir) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'Machine')
        $env:Path = "$env:Path;$binDir"
    }

    # Create Start Menu & optional Desktop shortcuts
    $icoPath = Join-Path -Path $InstallDir -ChildPath 'assets\nexorakit.ico'
    $psExe   = Join-Path -Path $env:SystemRoot -ChildPath 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $scArgs  = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstallDir\src\Main.ps1`" -GUI"

    $startMenuLnk = Join-Path -Path ([Environment]::GetFolderPath('CommonPrograms')) -ChildPath $script:CliShortcutName
    New-NexoraShortcut -ShortcutPath $startMenuLnk -TargetPath $psExe -Arguments $scArgs -WorkingDirectory $InstallDir -IconLocation $icoPath

    if ($CreateDesktopShortcut) {
        $desktopLnk = Join-Path -Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) -ChildPath $script:CliShortcutName
        New-NexoraShortcut -ShortcutPath $desktopLnk -TargetPath $psExe -Arguments $scArgs -WorkingDirectory $InstallDir -IconLocation $icoPath
    }

    # Register in Settings > Apps > Installed apps (separate from the desktop app's entry)
    $uninstKey = $script:CliUninstallKey
    if (-not (Test-Path -LiteralPath $uninstKey)) { New-Item -Path $uninstKey -Force | Out-Null }
    $uninstCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$InstallDir\Uninstall.ps1`""

    Set-ItemProperty -LiteralPath $uninstKey -Name 'DisplayName'     -Value 'NexoraKit Command Line' -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'Publisher'       -Value 'NexoraOne Solution' -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'DisplayVersion'  -Value $version -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'DisplayIcon'     -Value $icoPath -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'InstallLocation' -Value $InstallDir -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'UninstallString' -Value $uninstCmd -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'URLInfoAbout'    -Value 'https://nexorakit.nexoraonesolution.com' -Type String
    Set-ItemProperty -LiteralPath $uninstKey -Name 'NoModify'        -Value 1 -Type DWord
    Set-ItemProperty -LiteralPath $uninstKey -Name 'NoRepair'        -Value 1 -Type DWord

    return [PSCustomObject]@{
        Success    = $true
        Version    = $version
        InstallDir = $InstallDir
        Message    = "NexoraKit v$version installed to $InstallDir. Run 'nexorakit -GUI' from any terminal or use the Start Menu shortcut."
    }
}

function Compare-SemVer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Current,
        [Parameter(Mandatory = $true)][string]$Latest
    )

    $cClean = ($Current.TrimStart('v') -split '-')[0]
    $lClean = ($Latest.TrimStart('v') -split '-')[0]
    try {
        return ([version]$lClean -gt [version]$cClean)
    } catch {
        return ($lClean -ne $cClean)
    }
}

function Test-UpdateAvailable {
    [CmdletBinding()]
    param(
        [string]$RootPath,
        [string]$SettingsPath,
        [switch]$Force
    )

    $settings = Get-NexoraKitSettings -SettingsPath $SettingsPath
    $currentVer = Get-NexoraKitVersion -RootPath $RootPath

    if (-not $Force) {
        if (-not $settings.AutoUpdateCheck) {
            return [PSCustomObject]@{ UpdateAvailable = $false; CurrentVersion = $currentVer; LatestVersion = $currentVer; Skipped = 'Auto-update disabled' }
        }
        if ($settings.LastUpdateCheck) {
            try {
                $last = [DateTimeOffset]::Parse($settings.LastUpdateCheck)
                if ((([DateTimeOffset]::UtcNow) - $last).TotalHours -lt 24) {
                    return [PSCustomObject]@{ UpdateAvailable = $false; CurrentVersion = $currentVer; LatestVersion = $currentVer; Skipped = 'Checked within 24h' }
                }
            } catch { }
        }
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $headers = @{ 'User-Agent' = 'NexoraKit-Updater/1.0' }
        $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/NexoraOneSolution/nexorakit/releases/latest' -Headers $headers -TimeoutSec 8

        $settings.LastUpdateCheck = [DateTimeOffset]::UtcNow.ToString('o')
        [void](Save-NexoraKitSettings -Settings $settings -SettingsPath $SettingsPath)

        $latestVer = $release.tag_name.TrimStart('v')
        $hasUpdate = Compare-SemVer -Current $currentVer -Latest $latestVer
        $bundleAsset = $release.assets | Where-Object { $_.name -match '^NexoraKit-.*\.zip$' -and $_.name -notmatch 'Offline' } | Select-Object -First 1
        $sumsAsset   = $release.assets | Where-Object { $_.name -eq 'SHA256SUMS' } | Select-Object -First 1
        $sigAsset    = $release.assets | Where-Object { $_.name -eq 'SHA256SUMS.sig' } | Select-Object -First 1

        return [PSCustomObject]@{
            UpdateAvailable = $hasUpdate
            CurrentVersion  = $currentVer
            LatestVersion   = $latestVer
            ReleaseUrl      = $release.html_url
            BundleName      = if ($bundleAsset) { $bundleAsset.name } else { $null }
            BundleUrl       = if ($bundleAsset) { $bundleAsset.browser_download_url } else { $null }
            SumsUrl         = if ($sumsAsset) { $sumsAsset.browser_download_url } else { $null }
            SigUrl          = if ($sigAsset) { $sigAsset.browser_download_url } else { $null }
        }
    } catch {
        return [PSCustomObject]@{ UpdateAvailable = $false; CurrentVersion = $currentVer; LatestVersion = $currentVer; Error = $_.Exception.Message }
    }
}

function Invoke-SelfUpdate {
    [CmdletBinding()]
    param(
        [string]$InstallDir = (Get-CliInstallDir)
    )

    $info = Test-UpdateAvailable -RootPath $InstallDir -Force
    if (-not $info.UpdateAvailable) {
        return [PSCustomObject]@{ Success = $true; Updated = $false; Message = "Already up to date (v$($info.CurrentVersion))." }
    }
    if (-not $info.BundleUrl -or -not $info.SumsUrl) {
        return [PSCustomObject]@{ Success = $false; Updated = $false; Message = 'Latest release is missing bundle zip or SHA256SUMS.' }
    }

    Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'ReleaseTrust.psm1') -Force

    $tmp = Join-Path -Path $env:TEMP -ChildPath ('NexoraKit-Update-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    try {
        $zipPath  = Join-Path -Path $tmp -ChildPath $info.BundleName
        $sumsPath = Join-Path -Path $tmp -ChildPath 'SHA256SUMS'
        $sigPath  = Join-Path -Path $tmp -ChildPath 'SHA256SUMS.sig'
        $extPath  = Join-Path -Path $tmp -ChildPath 'extracted'

        Invoke-WebRequest -Uri $info.BundleUrl -OutFile $zipPath -UseBasicParsing
        Invoke-WebRequest -Uri $info.SumsUrl   -OutFile $sumsPath -UseBasicParsing
        if ($info.SigUrl) { Invoke-WebRequest -Uri $info.SigUrl -OutFile $sigPath -UseBasicParsing } else { $sigPath = $null }

        # Throws unless SHA256SUMS is signed by the pinned NexoraOne release key
        $expectedHash = Get-VerifiedReleaseHash -SumsPath $sumsPath -SignaturePath $sigPath -AssetName $info.BundleName
        $actualHash   = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($actualHash -ne $expectedHash) { throw "SHA256 mismatch: expected $expectedHash, got $actualHash" }

        Expand-Archive -LiteralPath $zipPath -DestinationPath $extPath -Force
        $res = Install-NexoraKitOnPC -SourceRoot $extPath -InstallDir $InstallDir
        return [PSCustomObject]@{ Success = $true; Updated = $true; Message = "Updated NexoraKit to v$($res.Version)." }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Export-ModuleMember -Function @(
    'Get-NexoraKitVersion',
    'Get-SettingsFilePath',
    'Get-NexoraKitSettings',
    'Save-NexoraKitSettings',
    'Get-CliInstallDir',
    'Test-NexoraKitInstalled',
    'Remove-LegacyCliInstall',
    'New-NexoraShortcut',
    'Install-NexoraKitOnPC',
    'Compare-SemVer',
    'Test-UpdateAvailable',
    'Invoke-SelfUpdate'
)
