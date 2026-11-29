<#
.SYNOPSIS
    One-time setup: creates the NexoraKit release signing key (RSA-3072),
    pins its public key in get.ps1, get.sh and src\modules\ReleaseTrust.psm1,
    and stores the private key as the GitHub secret NEXORAKIT_RELEASE_SIGNING_KEY.
.DESCRIPTION
    Requires PowerShell 7+ (pwsh) and the GitHub CLI (gh) logged in as a repo admin.
    The private key is written OUTSIDE the repository. Move it into a password
    manager or offline storage afterwards, then delete the file.
.EXAMPLE
    pwsh -File tools\New-ReleaseSigningKey.ps1
#>
[CmdletBinding()]
param(
    [string]$OutDir = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'NexoraKit-release-key'),
    [string]$Repo = 'NexoraOneSolution/nexorakit',
    [switch]$SkipGitHubSecret,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'Run this with PowerShell 7+: pwsh -File tools\New-ReleaseSigningKey.ps1' }

$root = Split-Path -Parent $PSScriptRoot
$trustPath = Join-Path $root 'src\modules\ReleaseTrust.psm1'
$getPs1    = Join-Path $root 'get.ps1'
$getSh     = Join-Path $root 'get.sh'

if (-not $Force -and (Get-Content -LiteralPath $trustPath -Raw) -notmatch 'REPLACE_WITH_RELEASE_PUBLIC_KEY_MODULUS') {
    throw 'A release public key is already pinned. Re-run with -Force only if you are intentionally rotating the key (old releases will stop verifying for updated clients).'
}

if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
$privPath = Join-Path $OutDir 'nexorakit-release-signing-key.pem'
$pubPath  = Join-Path $OutDir 'nexorakit-release-signing-pub.pem'
if ((Test-Path -LiteralPath $privPath) -and -not $Force) { throw "Key already exists at $privPath. Use -Force to overwrite." }

$rsa = [System.Security.Cryptography.RSA]::Create(3072)
[IO.File]::WriteAllText($privPath, $rsa.ExportPkcs8PrivateKeyPem())
[IO.File]::WriteAllText($pubPath, $rsa.ExportSubjectPublicKeyInfoPem())
$p = $rsa.ExportParameters($false)
$modulus  = [Convert]::ToBase64String($p.Modulus)
$exponent = [Convert]::ToBase64String($p.Exponent)
$pubPem   = $rsa.ExportSubjectPublicKeyInfoPem().Trim()

# Restrict the private key file to the current user
& icacls.exe $privPath /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null

function Set-PinnedBlock {
    param([string]$Path, [string]$NewBlock)
    $text = [IO.File]::ReadAllText($Path)
    $pattern = '(?s)# BEGIN NEXORAKIT RELEASE PUBLIC KEY.*?# END NEXORAKIT RELEASE PUBLIC KEY'
    if ($text -notmatch $pattern) { throw "Pin markers not found in $Path" }
    $text = [regex]::Replace($text, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $NewBlock })
    [IO.File]::WriteAllText($Path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

$psBlock = "# BEGIN NEXORAKIT RELEASE PUBLIC KEY`n`$script:ReleasePublicKeyModulus  = '$modulus'`n`$script:ReleasePublicKeyExponent = '$exponent'`n# END NEXORAKIT RELEASE PUBLIC KEY"
Set-PinnedBlock -Path $trustPath -NewBlock $psBlock
Set-PinnedBlock -Path $getPs1 -NewBlock ($psBlock -replace '\$script:', '$')
Set-PinnedBlock -Path $getSh -NewBlock "# BEGIN NEXORAKIT RELEASE PUBLIC KEY`nNEXORAKIT_RELEASE_PUBKEY='$pubPem'`n# END NEXORAKIT RELEASE PUBLIC KEY"

if (-not $SkipGitHubSecret) {
    Get-Content -LiteralPath $privPath -Raw | gh secret set NEXORAKIT_RELEASE_SIGNING_KEY -R $Repo
    if ($LASTEXITCODE -ne 0) { throw 'gh secret set failed. Is gh logged in as a repo admin?' }
    Write-Host 'Stored private key as GitHub secret NEXORAKIT_RELEASE_SIGNING_KEY.' -ForegroundColor Green
}

$rsa.Dispose()
Write-Host ''
Write-Host 'Public key pinned in: get.ps1, get.sh, src\modules\ReleaseTrust.psm1' -ForegroundColor Green
Write-Host "Private key backup:   $privPath" -ForegroundColor Yellow
Write-Host 'NEXT: move the private key file into your password manager / offline USB, then delete it from disk.' -ForegroundColor Yellow
Write-Host 'Then commit the three pinned files and release a new version.' -ForegroundColor Yellow
