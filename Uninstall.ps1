<#
.SYNOPSIS
    NexoraKit Uninstaller.
.DESCRIPTION
    Removes Start Menu and Desktop shortcuts, removes the bin directory from
    Machine PATH, removes the HKLM Uninstall registry entry, and deletes
    %ProgramFiles%\NexoraKit.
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

$InstallDir = Join-Path -Path $env:ProgramFiles -ChildPath 'NexoraKit'
$BinDir     = Join-Path -Path $InstallDir -ChildPath 'bin'

# 1. Remove shortcuts
foreach ($lnk in @(
    (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'NexoraKit.lnk'),
    (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'NexoraKit.lnk')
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

# 3. Remove Uninstall registry key
$uninstKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NexoraKit'
if (Test-Path -LiteralPath $uninstKey) {
    Remove-Item -LiteralPath $uninstKey -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. Optionally remove ProgramData
if ($RemoveUserData) {
    $dataDir = Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit'
    if (Test-Path -LiteralPath $dataDir) {
        Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 5. Remove InstallDir (use delayed cmd if running from inside InstallDir)
if (Test-Path -LiteralPath $InstallDir) {
    Start-Process -FilePath 'cmd.exe' -WindowStyle Hidden -ArgumentList "/c ping -n 2 127.0.0.1 >nul & rmdir /s /q `"$InstallDir`""
}

if (-not $Silent) {
    Write-Host 'NexoraKit has been uninstalled.' -ForegroundColor Green
}
