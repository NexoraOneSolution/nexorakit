<#
.SYNOPSIS
    Creates the NexoraOne Kit for Android release signing key (run once, by the owner).

.DESCRIPTION
    - Makes a PKCS12 keystore with an RSA 4096 key (valid about 27 years) and a random password.
    - Saves the keystore and its password file in -OutDir (your offline vault folder). Keep both safe:
      losing the key means existing installs can never be updated by a new signed APK.
    - Writes the certificate's SHA-256 into android/signing-cert.sha256 (the release workflow refuses
      APKs signed with any other key). Commit that file in a pull request.
    - With -SetGitHubSecrets, stores the keystore and password as GitHub Actions secrets through the
      gh CLI. The values go straight from this script to GitHub, never to a chat or a log.

.EXAMPLE
    .\tools\New-AndroidSigningKey.ps1 -OutDir 'E:\04_Accounts_Access_SECRET\Signing_Keys\Android' -SetGitHubSecrets
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$OutDir,

    [switch]$SetGitHubSecrets,

    [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')]
    [string]$Repo = 'NexoraOneSolution/nexorakit',

    [string]$Alias = 'nexorakit-release'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
# keytool prints progress on stderr; Invoke-NativeTool keeps that from stopping Windows PowerShell 5.1.
Import-Module (Join-Path $repoRoot 'src\modules\Native.psm1') -Force
$pinFile = Join-Path $repoRoot 'android\signing-cert.sha256'
$keystore = Join-Path $OutDir 'nexorakit-android-release.jks'
$secretFile = Join-Path $OutDir 'nexorakit-android-release.password.txt'

if (Test-Path -LiteralPath $keystore) {
    throw "A keystore already exists at $keystore. Refusing to overwrite the release key."
}

$keytool = if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME 'bin\keytool.exe'))) {
    Join-Path $env:JAVA_HOME 'bin\keytool.exe'
} else {
    (Get-Command keytool -ErrorAction Stop).Source
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# Random 32-byte password, URL-safe base64. PKCS12 uses one password for the store and the key.
$bytes = New-Object byte[] 32
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$env:NK_ANDROID_KS_PASS = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')

try {
    $gen = Invoke-NativeTool $keytool @(
        '-genkeypair', '-keystore', $keystore, '-storetype', 'PKCS12', '-alias', $Alias,
        '-keyalg', 'RSA', '-keysize', '4096', '-validity', '10000',
        '-dname', 'CN=NexoraOne Solution, O=NexoraOne Solution',
        '-storepass:env', 'NK_ANDROID_KS_PASS', '-keypass:env', 'NK_ANDROID_KS_PASS')
    if ($gen.ExitCode -ne 0) { throw "keytool failed ($($gen.ExitCode)): $($gen.Errors -join ' ')" }

    $list = Invoke-NativeTool $keytool @('-list', '-v', '-keystore', $keystore, '-alias', $Alias, '-storepass:env', 'NK_ANDROID_KS_PASS')
    if ($list.ExitCode -ne 0) { throw "keytool -list failed ($($list.ExitCode)): $($list.Errors -join ' ')" }
    $listing = $list.Output
    $pattern = '^\s*SHA256:\s*([0-9A-Fa-f:]+)\s*$'
    $line = $listing | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if (-not ($line -match $pattern)) { throw 'Could not read the certificate SHA-256 from keytool.' }
    $sha = ($Matches[1] -replace ':', '').ToLowerInvariant()

    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($secretFile, @(
        "NexoraOne Kit for Android release key",
        "Keystore: $keystore",
        "Alias: $Alias",
        "Store and key password: $env:NK_ANDROID_KS_PASS",
        "Certificate SHA-256: $sha",
        "Created: $((Get-Date).ToString('yyyy-MM-dd'))",
        "Move this password into the KeePassXC vault, then delete this file."
    ) -join "`r`n", $utf8)

    $pin = @(
        '# SHA-256 of the NexoraOne Kit for Android release signing certificate.',
        "# Filled in once by tools/New-AndroidSigningKey.ps1. Changing it needs the owner's OK and a Claude review.",
        $sha
    ) -join "`n"
    [IO.File]::WriteAllText($pinFile, $pin + "`n", $utf8)

    if ($SetGitHubSecrets) {
        $gh = (Get-Command gh -ErrorAction Stop).Source
        $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
        $secrets = [ordered]@{
            ANDROID_KEYSTORE_BASE64   = $b64
            ANDROID_KEYSTORE_PASSWORD = $env:NK_ANDROID_KS_PASS
            ANDROID_KEY_PASSWORD      = $env:NK_ANDROID_KS_PASS
            ANDROID_KEY_ALIAS         = $Alias
        }
        foreach ($name in $secrets.Keys) {
            # gh reads the value from stdin, so it never appears in the process list.
            $secrets[$name] | & $gh secret set $name -R $Repo
            if ($LASTEXITCODE -ne 0) { throw "Setting GitHub secret $name failed." }
        }
        Write-Host "GitHub secrets set on $Repo."
    }

    Write-Host ''
    Write-Host "Keystore:        $keystore"
    Write-Host "Password file:   $secretFile  (move it into your vault)"
    Write-Host "Certificate SHA-256: $sha"
    Write-Host "Pinned in:       $pinFile  (commit this in a pull request)"
}
finally {
    Remove-Item Env:\NK_ANDROID_KS_PASS -ErrorAction SilentlyContinue
}
