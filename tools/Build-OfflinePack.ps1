<#
.SYNOPSIS
    Builds the NexoraKit Offline Installer Pack (.zip).
.DESCRIPTION
    Reads catalog/apps.json (or a specific -Preset), filters to redistributable
    apps by default, downloads installers via winget download or official direct
    URLs, computes SHA256 hashes, writes packages\offline-manifest.json, and
    creates dist\NexoraKit-Offline-<version>.zip.
.EXAMPLE
    .\tools\Build-OfflinePack.ps1 -Preset Office
#>
[CmdletBinding()]
param(
    [string]$Preset,
    [switch]$IncludeNonRedistributable,
    [switch]$DryRun,
    [string]$OutputDir
)

$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $RootDir 'src\modules\Install.psm1') -Force
Import-Module (Join-Path $RootDir 'src\modules\SelfInstall.psm1') -Force

$version = Get-NexoraKitVersion -RootPath $RootDir
if (-not $OutputDir) {
    $OutputDir = Join-Path -Path $RootDir -ChildPath 'dist'
}
if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$apps = if ($Preset) {
    Get-PresetApps -PresetName $Preset -RootPath $RootDir -OSFamily 'windows'
} else {
    Get-AppCatalog -RootPath $RootDir -OSFamily 'windows'
}

if (-not $IncludeNonRedistributable) {
    $apps = @($apps | Where-Object { $_.redistributable -eq $true })
}

$stageName = if ($Preset) { "NexoraKit-Offline-$Preset-$version" } else { "NexoraKit-Offline-$version" }
$stageDir  = Join-Path -Path $RootDir -ChildPath "offline-build\$stageName"
$pkgRoot   = Join-Path -Path $stageDir -ChildPath 'packages'

if (Test-Path -LiteralPath $stageDir) {
    Remove-Item -LiteralPath $stageDir -Recurse -Force
}
New-Item -ItemType Directory -Path $pkgRoot -Force | Out-Null

# Copy core toolkit files
foreach ($d in @('src', 'catalog', 'assets')) {
    $from = Join-Path -Path $RootDir -ChildPath $d
    if (Test-Path -LiteralPath $from) {
        Copy-Item -LiteralPath $from -Destination (Join-Path $stageDir $d) -Recurse -Force
    }
}
foreach ($f in @('VERSION', 'LICENSE', 'THIRD_PARTY_LICENSES.md', 'README.md', 'Start.cmd', 'Uninstall.ps1')) {
    $fromF = Join-Path -Path $RootDir -ChildPath $f
    if (Test-Path -LiteralPath $fromF) {
        Copy-Item -LiteralPath $fromF -Destination (Join-Path $stageDir $f) -Force
    }
}

$manifestEntries = New-Object System.Collections.ArrayList
$hasWinget = ($null -ne (Get-Command 'winget.exe' -ErrorAction SilentlyContinue))

foreach ($app in $apps) {
    $appDir = Join-Path -Path $pkgRoot -ChildPath $app.id
    New-Item -ItemType Directory -Path $appDir -Force | Out-Null

    if ($DryRun) {
        [void]$manifestEntries.Add([PSCustomObject]@{
            id           = $app.id
            name         = $app.name
            relativePath = "$($app.id)\placeholder.exe"
            sha256       = $null
            silentArgs   = if ($app.direct -and $app.direct.silentArgs) { $app.direct.silentArgs } else { '/S' }
            dryRun       = $true
        })
        continue
    }

    $downloadedFile = $null
    if ($app.direct -and $app.direct.url -and (Test-OfficialDomainUrl -Url $app.direct.url -OfficialDomain $app.officialDomain)) {
        $target = Join-Path -Path $appDir -ChildPath "$($app.id)-setup.exe"
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $app.direct.url -OutFile $target -UseBasicParsing
            if (Test-Path -LiteralPath $target) { $downloadedFile = Get-Item -LiteralPath $target }
        } catch {
            Write-Warning "Direct download failed for $($app.id): $($_.Exception.Message)"
        }
    }

    if (-not $downloadedFile -and $hasWinget -and $app.winget) {
        try {
            & winget.exe download --id $app.winget --exact --directory "$appDir" --accept-package-agreements --accept-source-agreements 2>&1 | Out-Null
            $downloadedFile = Get-ChildItem -LiteralPath $appDir -File -Include *.exe,*.msi,*.msix,*.msixbundle | Select-Object -First 1
        } catch {
            Write-Warning "winget download failed for $($app.id): $($_.Exception.Message)"
        }
    }

    if ($downloadedFile) {
        $hash = (Get-FileHash -LiteralPath $downloadedFile.FullName -Algorithm SHA256).Hash.ToUpperInvariant()
        [void]$manifestEntries.Add([PSCustomObject]@{
            id           = $app.id
            name         = $app.name
            relativePath = "$($app.id)\$($downloadedFile.Name)"
            sha256       = $hash
            silentArgs   = if ($app.direct -and $app.direct.silentArgs) { $app.direct.silentArgs } else { '/S' }
        })
    } else {
        Remove-Item -LiteralPath $appDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$manifest = [PSCustomObject]@{
    version   = $version
    preset    = if ($Preset) { $Preset } else { 'all-redistributable' }
    builtAt   = (Get-Date).ToString('o')
    packages  = @($manifestEntries)
}
$manifestPath = Join-Path -Path $pkgRoot -ChildPath 'offline-manifest.json'
$manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

$zipPath = Join-Path -Path $OutputDir -ChildPath "$stageName.zip"
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
Compress-Archive -Path "$stageDir\*" -DestinationPath $zipPath -CompressionLevel Optimal

$zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()
Write-Host "Built offline pack: $zipPath" -ForegroundColor Green
Write-Host "SHA256: $zipHash" -ForegroundColor Cyan

return [PSCustomObject]@{
    ZipPath      = $zipPath
    Sha256       = $zipHash
    PackageCount = $manifestEntries.Count
    ManifestPath = $manifestPath
}
