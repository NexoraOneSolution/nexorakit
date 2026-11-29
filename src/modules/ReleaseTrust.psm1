<#
.SYNOPSIS
    Verifies that a NexoraKit release was signed by NexoraOne Solution.
.DESCRIPTION
    The release workflow signs SHA256SUMS with the NexoraOne release key
    (RSA-3072, PKCS#1 v1.5, SHA-256) and uploads SHA256SUMS.sig.
    Clients pin the public key below, so a stolen GitHub token alone cannot
    publish a release that NexoraKit will run.

    The same public key is embedded in get.ps1 and get.sh. Run
    tools\New-ReleaseSigningKey.ps1 once to create the key, pin it in all three
    files and store the private key as the GitHub secret.
#>

# BEGIN NEXORAKIT RELEASE PUBLIC KEY
$script:ReleasePublicKeyModulus  = '5m1YuCkkFVG+cis2n4k5iixarUROkioNZo3i92OwLslSZGxbQEbWzobOs533SnJQ02ua8xgWUgreDTpwZKviZ+irTnKwl1Q0awfKsFHjR3IX5Ws/46qDyYSPWgnVB7O8GcSka74jLSgZCHBji2pNqsjRpaiX7SWOxWMs3BDbUHAMa6Bj3fgFqunOyC9RlkR35aSCTk6PUPqV6p3JyWsmLEUDXmty1vaQjvgAPJUGdY43i0hFNx4Kjt4OAyxmnjPNSc5CVUu+RjvgsT8WTolH2ZBPsY3hrnXkhrW6JRIZl8DtEMb+YES0tHVjsZb7JQxsm60o6qzaPxHhP1H5NgVQQJ0PGnY6S4hm585Dhmoh+dDq/NqGT3fkk03cHrqIseEnB0a/wX2Z7TRGUlF9igpPObCuAujJlYu/1SE8hTJpR5OyFLB5MiZ8KeTrAoagBXsBR5Ii9jhttY/o3hq3XqIDhCwgF3gKvXyvlNt325pPYHTL50aM9ExZr2UjHweoOFfd'
$script:ReleasePublicKeyExponent = 'AQAB'
# END NEXORAKIT RELEASE PUBLIC KEY

function Test-ReleaseKeyConfigured {
    [CmdletBinding()]
    param([string]$Modulus = $script:ReleasePublicKeyModulus)
    return ($Modulus -and $Modulus -notlike 'REPLACE_WITH_*')
}

function Test-ReleaseSignature {
    <#
    .SYNOPSIS
        Returns $true when SignaturePath is a valid RSA/SHA-256 signature of DataPath.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$DataPath,
        [Parameter(Mandatory = $true)][string]$SignaturePath,
        [string]$Modulus = $script:ReleasePublicKeyModulus,
        [string]$Exponent = $script:ReleasePublicKeyExponent
    )

    if (-not (Test-ReleaseKeyConfigured -Modulus $Modulus)) { return $false }
    if (-not (Test-Path -LiteralPath $DataPath -PathType Leaf)) { return $false }
    if (-not (Test-Path -LiteralPath $SignaturePath -PathType Leaf)) { return $false }

    $rsa = $null
    try {
        $params = New-Object System.Security.Cryptography.RSAParameters
        $params.Modulus  = [Convert]::FromBase64String($Modulus)
        $params.Exponent = [Convert]::FromBase64String($Exponent)
        $rsa = New-Object System.Security.Cryptography.RSACng
        $rsa.ImportParameters($params)
        $data = [IO.File]::ReadAllBytes($DataPath)
        $sig  = [IO.File]::ReadAllBytes($SignaturePath)
        return $rsa.VerifyData($data, $sig, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    } catch {
        return $false
    } finally {
        if ($rsa) { $rsa.Dispose() }
    }
}

function Get-VerifiedReleaseHash {
    <#
    .SYNOPSIS
        Verifies SHA256SUMS against its signature, then returns the expected hash for AssetName.
        Throws if the signature is missing or invalid (once the release key is configured).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$SumsPath,
        [string]$SignaturePath,
        [Parameter(Mandatory = $true)][string]$AssetName,
        [string]$Modulus = $script:ReleasePublicKeyModulus,
        [string]$Exponent = $script:ReleasePublicKeyExponent
    )

    if (Test-ReleaseKeyConfigured -Modulus $Modulus) {
        if (-not $SignaturePath -or -not (Test-ReleaseSignature -DataPath $SumsPath -SignaturePath $SignaturePath -Modulus $Modulus -Exponent $Exponent)) {
            throw 'Release signature verification FAILED. This download was not signed by NexoraOne Solution. Aborting.'
        }
    } else {
        Write-Warning 'Release signing key is not configured in this build; only the SHA256 checksum is checked.'
    }

    $line = Get-Content -LiteralPath $SumsPath | Where-Object { ($_ -split '\s+', 2)[1] -eq $AssetName -or ($_ -split '\s+', 2)[1] -eq "*$AssetName" } | Select-Object -First 1
    if (-not $line) { throw "Checksum entry for '$AssetName' not found in SHA256SUMS." }
    return ($line -split '\s+')[0].Trim().ToUpperInvariant()
}

Export-ModuleMember -Function @('Test-ReleaseKeyConfigured', 'Test-ReleaseSignature', 'Get-VerifiedReleaseHash')
