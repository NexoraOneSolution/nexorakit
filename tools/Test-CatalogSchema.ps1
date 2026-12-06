<#
.SYNOPSIS
    Validates catalog/apps.json schema and officialDomain constraints for CI.
#>
[CmdletBinding()]
param(
    [string]$RootPath
)

$ErrorActionPreference = 'Stop'
if (-not $RootPath) { $RootPath = Split-Path -Parent $PSScriptRoot }
Import-Module (Join-Path $RootPath 'src\modules\Install.psm1') -Force

$catalogPath = Join-Path $RootPath 'catalog\apps.json'
$catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json

if ($catalog.Count -lt 80) {
    throw "Catalog must contain at least 80 apps (found $($catalog.Count))."
}

$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($app in $catalog) {
    if (-not $seen.Add($app.id)) {
        throw "Duplicate app ID found: $($app.id)"
    }
    foreach ($req in @('id', 'name', 'category', 'officialDomain', 'publisher', 'license')) {
        if ([string]::IsNullOrWhiteSpace($app.$req)) {
            throw "App '$($app.id)' is missing required field '$req'."
        }
    }
    if (-not ($app.redistributable -is [bool])) {
        throw "App '$($app.id)' must have boolean 'redistributable'."
    }
    if ($app.direct -and $app.direct.url) {
        if (-not (Test-OfficialDomainUrl -Url $app.direct.url -OfficialDomain $app.officialDomain)) {
            throw "App '$($app.id)' direct.url '$($app.direct.url)' does not match officialDomain '$($app.officialDomain)' over HTTPS."
        }
    }
    if ($app.githubRelease) {
        if ($app.githubRelease.repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
            throw "App '$($app.id)' githubRelease.repo must be 'owner/name'."
        }
        foreach ($patternField in @('asset', 'assetArm64')) {
            $pattern = [string]$app.githubRelease.$patternField
            if ($patternField -eq 'asset' -and -not $pattern) {
                throw "App '$($app.id)' githubRelease.asset is required."
            }
            if ($pattern) {
                try { [void][regex]::new($pattern) } catch { throw "App '$($app.id)' githubRelease.$patternField is not a valid regex." }
            }
        }
        if ($app.officialDomain -ne 'github.com') {
            throw "App '$($app.id)' installs from a GitHub release, so officialDomain must be github.com."
        }
    }
    if ($app.PSObject.Properties['icon']) {
        if ($app.icon -notmatch '^icons/[A-Za-z0-9][A-Za-z0-9._-]*\.(png|svg)$') {
            throw "App '$($app.id)' has an invalid icon path '$($app.icon)'."
        }
        $iconPath = Join-Path (Join-Path $RootPath 'catalog') ($app.icon -replace '/', '\')
        if (-not (Test-Path -LiteralPath $iconPath -PathType Leaf)) {
            throw "App '$($app.id)' icon file not found: $iconPath"
        }
        if ([System.IO.Path]::GetExtension($iconPath) -eq '.png') {
            Add-Type -AssemblyName System.Drawing
            $iconImage = [System.Drawing.Image]::FromFile($iconPath)
            try {
                if ($iconImage.Width -ne 64 -or $iconImage.Height -ne 64) {
                    throw "App '$($app.id)' PNG icon must be 64x64 (found $($iconImage.Width)x$($iconImage.Height))."
                }
            }
            finally {
                $iconImage.Dispose()
            }
        }
        else {
            $iconXml = New-Object System.Xml.XmlDocument
            $iconXml.XmlResolver = $null
            $iconXml.Load($iconPath)
            if ($iconXml.DocumentElement.LocalName -ne 'svg' -or $iconXml.SelectNodes("//*[local-name()='script']").Count -gt 0) {
                throw "App '$($app.id)' SVG icon must have an SVG root and no script elements."
            }
            foreach ($element in $iconXml.SelectNodes('//*')) {
                foreach ($attribute in $element.Attributes) {
                    if ($attribute.LocalName -match '^on' -or ($attribute.LocalName -eq 'href' -and $attribute.Value -notmatch '^(#|data:image/)')) {
                        throw "App '$($app.id)' SVG icon contains an active or external reference."
                    }
                }
            }
        }
    }
}

Write-Host "Catalog schema & officialDomain check passed ($($catalog.Count) apps)." -ForegroundColor Green

$isosPath = Join-Path $RootPath 'catalog\isos.json'
if (-not (Test-Path -LiteralPath $isosPath -PathType Leaf)) {
    throw "ISO catalog not found: $isosPath"
}
$isos = Get-Content -LiteralPath $isosPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($isos.Count -lt 15) {
    throw "ISO catalog must contain at least 15 entries (found $($isos.Count))."
}

$validGroups = @('windows', 'windows-legacy', 'rescue', 'linux', 'macos', 'raspberrypi')
$validModes = @('wim-copy', 'raw', 'none')
$validCatalogModes = @('bring-your-own')
$seenIsos = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

foreach ($iso in $isos) {
    if (-not $seenIsos.Add($iso.id)) {
        throw "Duplicate ISO ID found: $($iso.id)"
    }
    if ($iso.id -match '(?i)tiny\s*1[01]' -or $iso.name -match '(?i)\btiny\s*1[01]\b') {
        throw "Disallowed unofficial ISO entry: $($iso.id)"
    }
    if ($iso.PSObject.Properties['mode'] -and $validCatalogModes -notcontains $iso.mode) {
        throw "ISO '$($iso.id)' has disallowed mode '$($iso.mode)'. Only original bring-your-own images are allowed."
    }
    foreach ($flagName in @('modified', 'isModified')) {
        if ($iso.PSObject.Properties[$flagName]) {
            if (-not ($iso.$flagName -is [bool])) {
                throw "ISO '$($iso.id)' must have boolean '$flagName'."
            }
            if ($iso.$flagName) {
                throw "Disallowed modified ISO entry: $($iso.id)"
            }
        }
    }
    foreach ($req in @('id', 'name', 'group', 'writeMode')) {
        if ([string]::IsNullOrWhiteSpace($iso.$req)) {
            throw "ISO '$($iso.id)' is missing required field '$req'."
        }
    }
    if ($validGroups -notcontains $iso.group) {
        throw "ISO '$($iso.id)' has invalid group '$($iso.group)'."
    }
    if ($validModes -notcontains $iso.writeMode) {
        throw "ISO '$($iso.id)' has invalid writeMode '$($iso.writeMode)'."
    }
    if ($null -eq $iso.minUsbGB -or [int]$iso.minUsbGB -lt 1) {
        throw "ISO '$($iso.id)' must have minUsbGB >= 1."
    }
    foreach ($pageProperty in @('downloadPage', 'checksumPage')) {
        if ($iso.PSObject.Properties[$pageProperty] -and $iso.$pageProperty) {
            if ([string]::IsNullOrWhiteSpace($iso.officialDomain)) {
                throw "ISO '$($iso.id)' has $pageProperty but is missing officialDomain."
            }
            if (-not (Test-OfficialDomainUrl -Url $iso.$pageProperty -OfficialDomain $iso.officialDomain)) {
                throw "ISO '$($iso.id)' $pageProperty '$($iso.$pageProperty)' does not match officialDomain '$($iso.officialDomain)' over HTTPS."
            }
        }
    }
    $directUrl = $iso.PSObject.Properties['downloadUrl']
    $directHash = $iso.PSObject.Properties['downloadSha256']
    if ($directUrl -or $directHash) {
        if (-not $directUrl -or -not $directHash -or -not $iso.downloadUrl -or $iso.downloadSha256 -notmatch '^[A-Fa-f0-9]{64}$') {
            throw "ISO '$($iso.id)' direct download requires both downloadUrl and a 64-character SHA-256."
        }
        if (-not (Test-OfficialDomainUrl -Url $iso.downloadUrl -OfficialDomain $iso.officialDomain)) {
            throw "ISO '$($iso.id)' downloadUrl '$($iso.downloadUrl)' does not match officialDomain '$($iso.officialDomain)' over HTTPS."
        }
        if ([IO.Path]::GetExtension(([Uri]$iso.downloadUrl).AbsolutePath) -notin @('.iso', '.img')) {
            throw "ISO '$($iso.id)' downloadUrl must point to an .iso or .img file."
        }
    }
}

Write-Host "ISO catalog schema & officialDomain check passed ($($isos.Count) entries)." -ForegroundColor Green

$androidPath = Join-Path $RootPath 'catalog\android-apps.json'
if (-not (Test-Path -LiteralPath $androidPath -PathType Leaf)) {
    throw "Android catalog not found: $androidPath"
}
$androidApps = Get-Content -LiteralPath $androidPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($androidApps.Count -lt 25) {
    throw "Android catalog must contain at least 25 apps (found $($androidApps.Count))."
}

$seenAndroid = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$seenAndroidPackageIds = @{}
$reasonedAndroidApps = 0
foreach ($app in $androidApps) {
    if (-not $seenAndroid.Add($app.id)) {
        throw "Duplicate Android app ID found: $($app.id)"
    }
    if ($app.id -notmatch '^[a-z0-9-]+$') {
        throw "Invalid Android app ID '$($app.id)'."
    }
    foreach ($req in @('id', 'name', 'category', 'description', 'officialApkUrl', 'officialDomain', 'license')) {
        if ([string]::IsNullOrWhiteSpace($app.$req)) {
            throw "Android app '$($app.id)' is missing required field '$req'."
        }
    }
    if (-not $app.playId -and -not $app.fdroidId -and -not $app.packageName) {
        throw "Android app '$($app.id)' must include a playId, fdroidId or packageName package ID."
    }
    if (-not (Test-OfficialDomainUrl -Url $app.officialApkUrl -OfficialDomain $app.officialDomain)) {
        throw "Android app '$($app.id)' officialApkUrl '$($app.officialApkUrl)' does not match officialDomain '$($app.officialDomain)' over HTTPS."
    }
    if (@('github', 'fdroid', 'direct', 'page') -notcontains $app.source) {
        throw "Android app '$($app.id)' has invalid source '$($app.source)' (github, fdroid, direct or page)."
    }
    if ($app.source -eq 'github' -and ($app.githubRepo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' -or -not $app.githubAsset)) {
        throw "Android app '$($app.id)' uses source 'github' but lacks a valid githubRepo and githubAsset."
    }
    if ($app.source -eq 'fdroid' -and -not $app.fdroidId) {
        throw "Android app '$($app.id)' uses source 'fdroid' but has no fdroidId."
    }
    if ($app.signingCertSha256 -and $app.signingCertSha256 -notmatch '^[0-9a-fA-F]{64}$') {
        throw "Android app '$($app.id)' signingCertSha256 must be empty or 64 hex chars."
    }
    foreach ($packageField in @('playId', 'fdroidId', 'packageName')) {
        $packageId = [string]$app.$packageField
        if ($packageId) {
            if ($packageId -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$') {
                throw "Android app '$($app.id)' has an invalid $packageField package ID '$packageId'."
            }
            if ($seenAndroidPackageIds.ContainsKey($packageId) -and $seenAndroidPackageIds[$packageId] -ne $app.id) {
                throw "Duplicate Android package ID '$packageId' found in '$($seenAndroidPackageIds[$packageId])' and '$($app.id)'."
            }
            $seenAndroidPackageIds[$packageId] = $app.id
        }
    }
    if ($app.PSObject.Properties['whyHere']) {
        $reasonedAndroidApps++
        if (@('notOnPlay', 'playVersionOutdated') -notcontains $app.whyHere) {
            throw "Android app '$($app.id)' has invalid whyHere '$($app.whyHere)'."
        }
        if ($app.whyHere -eq 'notOnPlay' -and $app.playId) {
            throw "Android app '$($app.id)' is marked notOnPlay but has playId '$($app.playId)'."
        }
        if ($app.whyHere -eq 'playVersionOutdated' -and -not $app.playId) {
            throw "Android app '$($app.id)' is marked playVersionOutdated but has no playId."
        }
    }
}
if ($reasonedAndroidApps -lt 20) {
    throw "Android catalog must have at least 20 apps with a verified whyHere reason (found $reasonedAndroidApps)."
}

Write-Host "Android catalog schema & officialDomain check passed ($($androidApps.Count) apps)." -ForegroundColor Green
