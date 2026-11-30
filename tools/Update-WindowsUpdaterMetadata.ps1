[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$MetadataPath,

    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$SignedDirectory
)

$ErrorActionPreference = 'Stop'
$expectedWindowsPlatforms = @('windows-x86_64', 'windows-x86_64-msi', 'windows-x86_64-nsis')
$signedInstallers = @(Get-ChildItem -LiteralPath $SignedDirectory -File | Where-Object { $_.Extension -in '.exe', '.msi' })
if ($signedInstallers.Count -ne 2) {
    throw "Expected exactly two signed Windows installers (.exe and .msi), found $($signedInstallers.Count)."
}

$json = Get-Content -LiteralPath $MetadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $json.platforms) { throw 'Updater metadata does not contain a platforms object.' }
$platforms = @($json.platforms.PSObject.Properties)
$windowsPlatforms = @($platforms | Where-Object { $_.Name -like 'windows-*' })
foreach ($expected in $expectedWindowsPlatforms) {
    if (-not ($windowsPlatforms | Where-Object { $_.Name -eq $expected })) {
        throw "Updater metadata is missing expected Windows platform '$expected'."
    }
}
if ($windowsPlatforms.Count -lt $expectedWindowsPlatforms.Count) {
    throw "Expected at least $($expectedWindowsPlatforms.Count) Windows platform entries, found $($windowsPlatforms.Count)."
}

$matchedInstallers = @{}
foreach ($platform in $windowsPlatforms) {
    if (-not $platform.Value.url) { throw "Windows updater platform '$($platform.Name)' has no URL." }
    try {
        $uri = New-Object -TypeName System.Uri -ArgumentList ([string]$platform.Value.url)
    } catch {
        throw "Windows updater platform '$($platform.Name)' has an invalid URL."
    }
    $name = [Uri]::UnescapeDataString([IO.Path]::GetFileName($uri.AbsolutePath))
    if (-not $name) { throw "Windows updater platform '$($platform.Name)' has no installer filename." }

    $installer = Join-Path -Path $SignedDirectory -ChildPath $name
    $signaturePath = "$installer.sig"
    if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) {
        throw "Windows updater platform '$($platform.Name)' references missing signed installer '$name'."
    }
    if (-not (Test-Path -LiteralPath $signaturePath -PathType Leaf)) {
        throw "Windows updater platform '$($platform.Name)' is missing signature '$name.sig'."
    }
    $signature = (Get-Content -LiteralPath $signaturePath -Raw -Encoding UTF8).Trim()
    if (-not $signature) { throw "Windows updater signature '$name.sig' is empty." }

    $platform.Value.signature = $signature
    $matchedInstallers[$name] = $true
}

foreach ($installer in $signedInstallers) {
    if (-not $matchedInstallers.ContainsKey($installer.Name)) {
        throw "Signed installer '$($installer.Name)' does not match any Windows updater platform URL."
    }
}
foreach ($platform in $platforms) {
    if (-not $platform.Value.url -or -not $platform.Value.signature) {
        throw "Updater platform '$($platform.Name)' is missing a URL or signature."
    }
}

$absolutePath = [IO.Path]::GetFullPath($MetadataPath)
$temporaryPath = "$absolutePath.nexorakit.tmp"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($temporaryPath, (($json | ConvertTo-Json -Depth 20) + "`n"), $utf8NoBom)
Move-Item -LiteralPath $temporaryPath -Destination $absolutePath -Force
Write-Host "Updated signatures for $($windowsPlatforms.Count) Windows updater entries across $($matchedInstallers.Count) installers."
