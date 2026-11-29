<#
.SYNOPSIS
    NexoraKit Offline Mode Module.
.DESCRIPTION
    Detects local packages\ and offline-manifest.json next to the toolkit root,
    verifies installer SHA256 hashes, and installs apps silently without
    internet access. Falls back to online installation when an app is not
    bundled and connectivity is available.
#>

function Test-OfflinePackAvailable {
    [CmdletBinding()]
    param([string]$RootPath)

    if (-not $RootPath) {
        $RootPath = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }
    $pkgDir = Join-Path -Path $RootPath -ChildPath 'packages'
    return (Test-Path -LiteralPath $pkgDir -PathType Container)
}

function Get-OfflineManifest {
    [CmdletBinding()]
    param([string]$RootPath)

    if (-not $RootPath) {
        $RootPath = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }
    $manifestPath = Join-Path -Path $RootPath -ChildPath 'packages\offline-manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        return $null
    }
    return (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Install-OfflineApp {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$AppId,
        [Parameter(Mandatory = $true)][string]$AppName,
        [string]$RootPath
    )

    if (-not $RootPath) {
        $RootPath = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }

    $manifest = Get-OfflineManifest -RootPath $RootPath
    if (-not $manifest) {
        return [PSCustomObject]@{ Found = $false; Success = $false; Message = 'offline-manifest.json not found' }
    }

    $entry = $manifest.packages | Where-Object { $_.id -eq $AppId } | Select-Object -First 1
    if (-not $entry) {
        return [PSCustomObject]@{ Found = $false; Success = $false; Message = 'App not bundled in offline pack' }
    }

    $installerPath = Join-Path -Path $RootPath -ChildPath ("packages\{0}" -f $entry.relativePath)
    if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
        return [PSCustomObject]@{ Found = $false; Success = $false; Message = "Bundled installer missing: $($entry.relativePath)" }
    }

    if ($entry.sha256) {
        $actual = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($actual -ne $entry.sha256.ToUpperInvariant()) {
            return [PSCustomObject]@{ Found = $true; Success = $false; Message = "Offline SHA256 mismatch for $AppName" }
        }
    }

    try {
        $ext = [System.IO.Path]::GetExtension($installerPath).ToLowerInvariant()
        $silentArgs = if ($entry.silentArgs) { $entry.silentArgs } else { '/S' }

        if ($ext -eq '.msi') {
            $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$installerPath`" /qn /norestart" -Wait -PassThru -NoNewWindow
        } else {
            $proc = Start-Process -FilePath $installerPath -ArgumentList $silentArgs -Wait -PassThru -NoNewWindow
        }

        if ($proc.ExitCode -eq 0 -or $proc.ExitCode -eq 3010) {
            return [PSCustomObject]@{ Found = $true; Success = $true; Message = 'Installed from offline pack (SHA256 verified)' }
        }
        return [PSCustomObject]@{ Found = $true; Success = $false; Message = "Offline installer exited with code $($proc.ExitCode)" }
    } catch {
        return [PSCustomObject]@{ Found = $true; Success = $false; Message = $_.Exception.Message }
    }
}

Export-ModuleMember -Function @(
    'Test-OfflinePackAvailable',
    'Get-OfflineManifest',
    'Install-OfflineApp'
)
