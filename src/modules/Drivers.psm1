<#
.SYNOPSIS
    NexoraKit Driver Backup & Restore Module.
.DESCRIPTION
    Exports third-party drivers via pnputil, restores drivers from a backup
    folder, and opens Windows Update optional driver updates.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Export-DriversBackup {
    [CmdletBinding()]
    param(
        [string]$DestinationFolder
    )

    if (-not $DestinationFolder) {
        $DestinationFolder = Join-Path -Path $env:SystemDrive -ChildPath ("NexoraKit-Drivers-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }

    if (-not (Test-Path -LiteralPath $DestinationFolder)) {
        New-Item -ItemType Directory -Path $DestinationFolder -Force | Out-Null
    }

    [void](Invoke-NativeTool pnputil.exe @('/export-driver', '*', $DestinationFolder))
    $code = $LASTEXITCODE
    $infCount = @(Get-ChildItem -LiteralPath $DestinationFolder -Filter '*.inf' -Recurse -ErrorAction SilentlyContinue).Count

    return [PSCustomObject]@{
        Success     = ($code -eq 0)
        Folder      = $DestinationFolder
        DriverCount = $infCount
        Message     = if ($code -eq 0) { "Exported $infCount driver packages to $DestinationFolder" } else { "pnputil exited with code $code" }
    }
}

function Import-DriversRestore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceFolder
    )

    if (-not (Test-Path -LiteralPath $SourceFolder -PathType Container)) {
        return [PSCustomObject]@{ Success = $false; Message = "Driver backup folder not found: $SourceFolder" }
    }

    $pattern = Join-Path -Path $SourceFolder -ChildPath '*.inf'
    [void](Invoke-NativeTool pnputil.exe @('/add-driver', $pattern, '/subdirs', '/install'))
    $code = $LASTEXITCODE

    return [PSCustomObject]@{
        Success = ($code -eq 0 -or $code -eq 3010)
        Message = if ($code -eq 0 -or $code -eq 3010) { "Drivers restored from $SourceFolder" } else { "pnputil exited with code $code" }
    }
}

function Open-OptionalDriverUpdates {
    [CmdletBinding()]
    param()

    Start-Process 'ms-settings:windowsupdate-optionalupdates'
    return [PSCustomObject]@{ Success = $true; Message = 'Opened Windows Update Optional Updates.' }
}

Export-ModuleMember -Function @(
    'Export-DriversBackup',
    'Import-DriversRestore',
    'Open-OptionalDriverUpdates'
)
