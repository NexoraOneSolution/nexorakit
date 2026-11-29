<#
.SYNOPSIS
    NexoraKit Windows Bootstrapper.
.DESCRIPTION
    Forces TLS 1.2+, elevates to Administrator if needed, downloads the latest
    NexoraKit release bundle from GitHub Releases, verifies its SHA256 checksum,
    extracts it to %TEMP%\NexoraKit, runs src\Main.ps1, and cleans up on exit.
.EXAMPLE
    irm https://nexorakit.nexoraonesolution.com | iex
.EXAMPLE
    & ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Preset Office -Silent
#>
[CmdletBinding()]
param(
    [string]$Preset,
    [string]$Apps,
    [switch]$Silent,
    [switch]$GUI,
    [switch]$Install,
    [string]$OS,
    [string]$Version = 'latest',
    [string]$LocalPath
)

$ErrorActionPreference = 'Stop'

if ($Version -notmatch '^(latest|v?\d+\.\d+\.\d+)$') {
    throw "Invalid Version format '$Version'. Expected 'latest' or semver like '1.0.0'."
}

$ProductName = 'NexoraKit'
$GitHubRepo  = 'NexoraOneSolution/nexorakit'
$PrimaryUrl  = 'https://nexorakit.nexoraonesolution.com'
$FallbackUrl = "https://raw.githubusercontent.com/$GitHubRepo/main/get.ps1"

# 1. Force TLS 1.2+
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    Write-Warning "Could not configure TLS 1.2: $($_.Exception.Message)"
}

function Test-IsAdmin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Build-ForwardArgList {
    $argParts = New-Object System.Collections.Generic.List[string]
    if ($Preset)    { $argParts.Add("-Preset '$($Preset -replace "'", "''")'") }
    if ($Apps)      { $argParts.Add("-Apps '$($Apps -replace "'", "''")'") }
    if ($Silent)    { $argParts.Add('-Silent') }
    if ($GUI)       { $argParts.Add('-GUI') }
    if ($Install)   { $argParts.Add('-Install') }
    if ($OS)        { $argParts.Add("-OS '$($OS -replace "'", "''")'") }
    if ($Version -and $Version -ne 'latest') { $argParts.Add("-Version '$($Version -replace "'", "''")'") }
    if ($LocalPath) { $argParts.Add("-LocalPath '$($LocalPath -replace "'", "''")'") }
    return ($argParts -join ' ')
}

# 2. Check for admin rights; relaunch elevated if missing
if (-not (Test-IsAdmin)) {
    Write-Host "[$ProductName] Administrator privileges are required. Requesting elevation..." -ForegroundColor Yellow
    $forwardArgs = Build-ForwardArgList
    $psExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }

    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        $cmd = "& '$($PSCommandPath -replace "'", "''")' $forwardArgs"
    } else {
        $cmd = "try { `$s = Invoke-RestMethod '$PrimaryUrl' } catch { `$s = Invoke-RestMethod '$FallbackUrl' }; & ([scriptblock]::Create(`$s)) $forwardArgs"
    }

    Start-Process -FilePath $psExe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd)
    return
}

$tempRoot   = Join-Path -Path $env:TEMP -ChildPath $ProductName
$extractDir = Join-Path -Path $tempRoot -ChildPath 'app'

try {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Path $extractDir -Force | Out-Null

    if ($LocalPath) {
        if (-not (Test-Path -LiteralPath $LocalPath)) {
            throw "LocalPath not found: $LocalPath"
        }
        $mainScript = Join-Path -Path $LocalPath -ChildPath 'src\Main.ps1'
        if (-not (Test-Path -LiteralPath $mainScript)) {
            throw "Main.ps1 not found under LocalPath: $mainScript"
        }
        Write-Host "[$ProductName] Running from local path: $LocalPath" -ForegroundColor Cyan
        $entryScript = $mainScript
    } else {
        # 3. Download latest release bundle from GitHub Releases
        $releaseApi = if ($Version -eq 'latest') {
            "https://api.github.com/repos/$GitHubRepo/releases/latest"
        } else {
            "https://api.github.com/repos/$GitHubRepo/releases/tags/$Version"
        }

        Write-Host "[$ProductName] Checking latest release from GitHub..." -ForegroundColor Cyan
        $headers = @{ 'User-Agent' = "$ProductName-Bootstrapper/1.0" }
        $release = Invoke-RestMethod -Uri $releaseApi -Headers $headers

        $bundleAsset = $release.assets | Where-Object { $_.name -match '^NexoraKit-.*\.zip$' -and $_.name -notmatch 'Offline' } | Select-Object -First 1
        $sumsAsset   = $release.assets | Where-Object { $_.name -eq 'SHA256SUMS' -or $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1

        if (-not $bundleAsset) {
            throw "Release '$($release.tag_name)' does not contain a NexoraKit bundle zip."
        }
        if (-not $sumsAsset) {
            throw "Release '$($release.tag_name)' does not contain a SHA256SUMS file. Aborting for safety."
        }

        $zipPath  = Join-Path -Path $tempRoot -ChildPath $bundleAsset.name
        $sumsPath = Join-Path -Path $tempRoot -ChildPath $sumsAsset.name

        Write-Host "[$ProductName] Downloading $($bundleAsset.name) ($($release.tag_name))..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri $bundleAsset.browser_download_url -OutFile $zipPath -UseBasicParsing
        Invoke-WebRequest -Uri $sumsAsset.browser_download_url -OutFile $sumsPath -UseBasicParsing

        # 4. Verify SHA256 checksum
        $expectedLine = Get-Content -LiteralPath $sumsPath | Where-Object { $_ -match [regex]::Escape($bundleAsset.name) } | Select-Object -First 1
        if (-not $expectedLine) {
            throw "Checksum entry for '$($bundleAsset.name)' not found in $($sumsAsset.name)."
        }

        $expectedHash = ($expectedLine -split '\s+')[0].Trim().ToUpperInvariant()
        $actualHash   = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()

        if ($actualHash -ne $expectedHash) {
            throw "SHA256 verification failed for $($bundleAsset.name)! Expected: $expectedHash, Actual: $actualHash"
        }
        Write-Host "[$ProductName] SHA256 verified ($actualHash)." -ForegroundColor Green

        # 5. Extract bundle and run Main.ps1
        Write-Host "[$ProductName] Extracting bundle..." -ForegroundColor Cyan
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

        $entryScript = Join-Path -Path $extractDir -ChildPath 'src\Main.ps1'
        if (-not (Test-Path -LiteralPath $entryScript)) {
            $nested = Get-ChildItem -Path $extractDir -Filter 'Main.ps1' -Recurse | Select-Object -First 1
            if ($nested) {
                $entryScript = $nested.FullName
            } else {
                throw "src\Main.ps1 not found inside extracted bundle."
            }
        }
    }

    $mainParams = @{}
    if ($Preset) { $mainParams['Preset'] = $Preset }
    if ($Apps)   { $mainParams['Apps']   = $Apps }
    if ($Silent)  { $mainParams['Silent']  = $true }
    if ($GUI)     { $mainParams['GUI']     = $true }
    if ($Install) { $mainParams['Install'] = $true }
    if ($OS)      { $mainParams['OS']      = $OS }

    & $entryScript @mainParams
} finally {
    # 6. Clean up temp files on exit
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
