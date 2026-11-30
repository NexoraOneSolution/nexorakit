<#
.SYNOPSIS
    NexoraKit System & Environment Detection Module.
.DESCRIPTION
    Detects OS edition, build, architecture, free disk space, package managers
    (winget/choco), internet connectivity, and offline pack availability.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Test-IsAdministrator {
    [CmdletBinding()]
    param()

    if ($env:OS -eq 'Windows_NT' -or $PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows) {
        $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    return $false
}

function Get-NormalizedArchitecture {
    [CmdletBinding()]
    param()

    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) {
        $arch = $env:PROCESSOR_ARCHITEW6432
    }

    switch -Regex ($arch) {
        '^AMD64$|^x86_64$' { return 'x64' }
        '^ARM64$|^aarch64$' { return 'ARM64' }
        '^x86$|^i[3-6]86$'   { return 'x86' }
        default             { return $arch }
    }
}

function Test-OnlineConnectivity {
    [CmdletBinding()]
    param(
        [int]$TimeoutMs = 2500
    )

    $targets = @(
        @{ Host = 'www.msftconnecttest.com'; Port = 80 },
        @{ Host = 'github.com'; Port = 443 }
    )

    foreach ($t in $targets) {
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $iar = $client.BeginConnect($t.Host, $t.Port, $null, $null)
            $connected = $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
            if ($connected -and $client.Connected) {
                $client.EndConnect($iar)
                $client.Close()
                return $true
            }
            $client.Close()
        } catch {
            # Try next target
        }
    }
    return $false
}

function Get-SystemSummary {
    [CmdletBinding()]
    param(
        [string]$RootPath
    )

    $osCaption = 'Unknown OS'
    $osVersion = [Environment]::OSVersion.Version.ToString()
    $osBuild   = [Environment]::OSVersion.Version.Build
    $osId      = 'windows11'
    $osFamily  = 'windows'

    try {
        $cimOs = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $osCaption = $cimOs.Caption.Trim()
        $osVersion = $cimOs.Version
        $osBuild   = [int]$cimOs.BuildNumber

        if ($osCaption -match 'Server\s*2025') {
            $osId = 'windows-server-2025'
        } elseif ($osCaption -match 'Server\s*2022') {
            $osId = 'windows-server-2022'
        } elseif ($osCaption -match 'Server\s*2019') {
            $osId = 'windows-server-2019'
        } elseif ($osCaption -match 'Windows 11' -or $osBuild -ge 22000) {
            $osId = 'windows11'
        } elseif ($osCaption -match 'Windows 10') {
            $osId = 'windows10'
        }
    } catch {
        # Fallback to Environment.OSVersion
    }

    $arch = Get-NormalizedArchitecture

    $freeSpaceGB = 0
    try {
        $sysDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':') } else { 'C' }
        $driveInfo = Get-PSDrive -Name $sysDrive -ErrorAction Stop
        $freeSpaceGB = [math]::Round($driveInfo.Free / 1GB, 1)
    } catch {
        $freeSpaceGB = 0
    }

    $wingetCmd     = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    $wingetPresent = ($null -ne $wingetCmd)
    $wingetVersion = $null
    if ($wingetPresent) {
        try {
            $wingetVersion = ([string]((Invoke-NativeTool winget.exe @('--version')).Output | Select-Object -First 1)).Trim()
        } catch {
            $wingetVersion = 'installed'
        }
    }

    $chocoCmd     = Get-Command -Name 'choco.exe' -ErrorAction SilentlyContinue
    $chocoPresent = ($null -ne $chocoCmd)

    $isOnline = Test-OnlineConnectivity

    $offlineMode = $false
    $portableMode = $false
    if ($RootPath) {
        $packagesDir = Join-Path -Path $RootPath -ChildPath 'packages'
        if (Test-Path -LiteralPath $packagesDir -PathType Container) {
            $offlineMode = $true
        }
        $portableMode = Test-PortableUsbMode -RootPath $RootPath
    }

    return [PSCustomObject]@{
        OSFamily      = $osFamily
        OSId          = $osId
        OSName        = $osCaption
        Version       = $osVersion
        Build         = $osBuild
        Architecture  = $arch
        FreeDiskGB    = $freeSpaceGB
        WingetPresent = $wingetPresent
        WingetVersion = $wingetVersion
        ChocoPresent  = $chocoPresent
        IsOnline      = $isOnline
        OfflineMode   = $offlineMode
        PortableMode  = $portableMode
        IsAdmin       = (Test-IsAdministrator)
    }
}

function Test-PortableUsbMode {
    [CmdletBinding()]
    param([string]$RootPath)

    if (-not $RootPath) { return $false }
    if (Test-Path -LiteralPath (Join-Path -Path $RootPath -ChildPath 'portable.flag')) {
        return $true
    }
    try {
        $rootDrive = [System.IO.Path]::GetPathRoot($RootPath)
        if ($rootDrive) {
            $di = New-Object System.IO.DriveInfo($rootDrive)
            return ($di.DriveType -eq [System.IO.DriveType]::Removable)
        }
    } catch { }
    return $false
}

function Get-SupportedOSOptions {
    [CmdletBinding()]
    param()

    return @(
        [PSCustomObject]@{ Key = 'A'; Id = 'auto';                Family = 'auto';    Name = 'Auto-detect (recommended)' }
        [PSCustomObject]@{ Key = '1'; Id = 'windows11';           Family = 'windows'; Name = 'Windows 11' }
        [PSCustomObject]@{ Key = '2'; Id = 'windows10';           Family = 'windows'; Name = 'Windows 10' }
        [PSCustomObject]@{ Key = '3'; Id = 'windows-server-2022'; Family = 'windows'; Name = 'Windows Server 2019 / 2022 / 2025' }
        [PSCustomObject]@{ Key = '4'; Id = 'ubuntu-debian';       Family = 'linux';   Name = 'Ubuntu / Debian (Linux)' }
        [PSCustomObject]@{ Key = '5'; Id = 'fedora-rhel';         Family = 'linux';   Name = 'Fedora / RHEL (Linux)' }
        [PSCustomObject]@{ Key = '6'; Id = 'arch';                Family = 'linux';   Name = 'Arch Linux' }
        [PSCustomObject]@{ Key = '7'; Id = 'macos';               Family = 'macos';   Name = 'macOS' }
    )
}

function Resolve-SelectedOS {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Choice,

        [Parameter(Mandatory = $true)]
        [PSCustomObject]$DetectedSummary
    )

    $options = Get-SupportedOSOptions
    $match = $options | Where-Object { $_.Key -ieq $Choice -or $_.Id -ieq $Choice } | Select-Object -First 1

    if (-not $match -or $match.Id -eq 'auto') {
        return [PSCustomObject]@{
            Id           = $DetectedSummary.OSId
            Family       = $DetectedSummary.OSFamily
            Name         = $DetectedSummary.OSName
            Architecture = $DetectedSummary.Architecture
            IsLocalMatch = $true
        }
    }

    return [PSCustomObject]@{
        Id           = $match.Id
        Family       = $match.Family
        Name         = $match.Name
        Architecture = $DetectedSummary.Architecture
        IsLocalMatch = ($match.Family -eq $DetectedSummary.OSFamily)
    }
}

Export-ModuleMember -Function @(
    'Test-IsAdministrator',
    'Get-NormalizedArchitecture',
    'Test-OnlineConnectivity',
    'Test-PortableUsbMode',
    'Get-SystemSummary',
    'Get-SupportedOSOptions',
    'Resolve-SelectedOS'
)
