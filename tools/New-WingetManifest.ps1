<#
.SYNOPSIS
    Writes the winget manifests for a published NexoraOne Kit release.

.DESCRIPTION
    Downloads the Windows installer of the given GitHub release, hashes it and writes the three
    manifest files (version, installer, defaultLocale) that microsoft/winget-pkgs expects under
    manifests/n/NexoraOneSolution/NexoraKit/<version>/.

    Submit the folder with wingetcreate (winget install Microsoft.WingetCreate):
        wingetcreate submit --prtitle "New package: NexoraOneSolution.NexoraKit version <v>" <OutDir>
    Validate first with:
        winget validate --manifest <OutDir>

.EXAMPLE
    .\tools\New-WingetManifest.ps1 -Version 1.3.1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version,

    [string]$OutDir = (Join-Path ([IO.Path]::GetTempPath()) "winget-nexorakit-$Version"),

    [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')]
    [string]$Repo = 'NexoraOneSolution/nexorakit',

    [string]$ExpectedPublisher = 'SignPath Foundation'
)

$ErrorActionPreference = 'Stop'
$id = 'NexoraOneSolution.NexoraKit'
$schema = '1.6.0'
$file = "NexoraKit_${Version}_x64-setup.exe"
$url = "https://github.com/$Repo/releases/download/v$Version/$file"

$tmp = Join-Path ([IO.Path]::GetTempPath()) "nk-winget-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    $installer = Join-Path $tmp $file
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $installer -UseBasicParsing
    $sig = Get-AuthenticodeSignature -FilePath $installer
    if ($sig.Status -ne 'Valid') {
        throw "Installer Authenticode signature is not valid ($($sig.Status)); refusing to create a winget manifest."
    }
    $subject = [string]$sig.SignerCertificate.Subject
    if ($ExpectedPublisher -and $subject.IndexOf($ExpectedPublisher, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "Installer signer '$subject' does not match expected publisher '$ExpectedPublisher'."
    }
    $sha = (Get-FileHash -Path $installer -Algorithm SHA256).Hash.ToUpperInvariant()
    Write-Host "SHA256 $sha"
    Write-Host "Authenticode: $($sig.Status) ($subject)"
}
finally {
    Remove-Item -Recurse -Force -Path $tmp -ErrorAction SilentlyContinue
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$header = '# Created with NexoraOne Kit tools/New-WingetManifest.ps1'

$versionYaml = @"
$header
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.version.$schema.schema.json
PackageIdentifier: $id
PackageVersion: $Version
DefaultLocale: en-US
ManifestType: version
ManifestVersion: $schema
"@

$installerYaml = @"
$header
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.installer.$schema.schema.json
PackageIdentifier: $id
PackageVersion: $Version
InstallerType: nullsoft
Scope: machine
ElevationRequirement: elevatesSelf
UpgradeBehavior: install
MinimumOSVersion: 10.0.17763.0
InstallModes:
- interactive
- silent
Installers:
- Architecture: x64
  InstallerUrl: $url
  InstallerSha256: $sha
ManifestType: installer
ManifestVersion: $schema
"@

$localeYaml = @"
$header
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.defaultLocale.$schema.schema.json
PackageIdentifier: $id
PackageVersion: $Version
PackageLocale: en-US
Publisher: NexoraOne Solution
PublisherUrl: https://github.com/NexoraOneSolution
PublisherSupportUrl: https://github.com/$Repo/issues
PrivacyUrl: https://nexorakit.nexoraonesolution.com/privacy.html
PackageName: NexoraOne Kit
PackageUrl: https://nexorakit.nexoraonesolution.com
License: MIT
LicenseUrl: https://github.com/$Repo/blob/main/LICENSE
Copyright: Copyright (c) 2026 NexoraOne Solution
ShortDescription: Free all-in-one PC setup toolkit
Description: Install the apps you need from official sources, update everything, clean up and repair your PC, all from one free, open-source app.
Moniker: nexorakit
Tags:
- setup
- installer
- debloat
- cleanup
- drivers
- open-source
ReleaseNotesUrl: https://github.com/$Repo/releases/tag/v$Version
ManifestType: defaultLocale
ManifestVersion: $schema
"@

$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $OutDir "$id.yaml"), $versionYaml + "`n", $utf8)
[IO.File]::WriteAllText((Join-Path $OutDir "$id.installer.yaml"), $installerYaml + "`n", $utf8)
[IO.File]::WriteAllText((Join-Path $OutDir "$id.locale.en-US.yaml"), $localeYaml + "`n", $utf8)

Write-Host "Manifests written to $OutDir"
Get-ChildItem $OutDir | ForEach-Object { "  $($_.Name)" }
