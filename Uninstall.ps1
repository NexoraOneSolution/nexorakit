<#
.SYNOPSIS
    Uninstalls the NexoraKit command-line edition.
.DESCRIPTION
    Removes the "NexoraKit Console" shortcuts, the bin folder from the Machine PATH,
    the "NexoraKit Command Line" entry in Installed apps, and %ProgramFiles%\NexoraKit CLI.

    The desktop app (installed to %ProgramFiles%\NexoraKit by its own installer) is
    never touched; uninstall it from Settings > Apps.
#>
[CmdletBinding()]
param(
    [switch]$RemoveUserData,
    [switch]$Silent
)

$ErrorActionPreference = 'Stop'

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdmin)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    return
}

$InstallDir = Join-Path -Path $env:ProgramFiles -ChildPath 'NexoraKit CLI'
$BinDir     = Join-Path -Path $InstallDir -ChildPath 'bin'

# 1. Remove shortcuts (only the console ones)
foreach ($lnk in @(
    (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'NexoraKit Console.lnk'),
    (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'NexoraKit Console.lnk')
)) {
    if (Test-Path -LiteralPath $lnk) {
        Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue
    }
}

# 2. Remove from Machine PATH
$machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
if ($machinePath) {
    $filtered = @($machinePath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' -and $_.Trim() -ne $BinDir })
    [Environment]::SetEnvironmentVariable('Path', ($filtered -join ';'), 'Machine')
}

# 3. Remove the command-line Installed-apps entry
$uninstKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NexoraKitCLI'
if (Test-Path -LiteralPath $uninstKey) {
    Remove-Item -LiteralPath $uninstKey -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. Optionally remove ProgramData (shared settings/logs; the desktop app recreates it)
if ($RemoveUserData) {
    $dataDir = Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit'
    if (Test-Path -LiteralPath $dataDir) {
        Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 5. Remove the command-line folder (delayed, in case this script runs from inside it)
if ((Test-Path -LiteralPath $InstallDir) -and ((Split-Path -Leaf $InstallDir) -eq 'NexoraKit CLI')) {
    Start-Process -FilePath 'cmd.exe' -WindowStyle Hidden -ArgumentList "/c ping -n 2 127.0.0.1 >nul & rmdir /s /q `"$InstallDir`""
}

if (-not $Silent) {
    Write-Host 'The NexoraKit command line has been uninstalled.' -ForegroundColor Green
}
