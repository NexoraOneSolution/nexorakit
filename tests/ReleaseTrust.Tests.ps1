$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\ReleaseTrust.psm1') -Force
Import-Module (Join-Path $root 'src\modules\SecureData.psm1') -Force

Describe 'Release signature verification' {
    $rsa = New-Object System.Security.Cryptography.RSACng 3072
    $pub = $rsa.ExportParameters($false)
    $mod = [Convert]::ToBase64String($pub.Modulus)
    $exp = [Convert]::ToBase64String($pub.Exponent)

    $dir = Join-Path $env:TEMP ('nxk-trust-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    $sums = Join-Path $dir 'SHA256SUMS'
    $sig  = Join-Path $dir 'SHA256SUMS.sig'
    'abc123  NexoraKit-9.9.9.zip' | Set-Content -LiteralPath $sums -Encoding ASCII
    $sigBytes = $rsa.SignData([IO.File]::ReadAllBytes($sums), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    [IO.File]::WriteAllBytes($sig, $sigBytes)

    It 'Accepts a SHA256SUMS signed by the pinned key and returns the exact-match hash' {
        Test-ReleaseSignature -DataPath $sums -SignaturePath $sig -Modulus $mod -Exponent $exp | Should Be $true
        Get-VerifiedReleaseHash -SumsPath $sums -SignaturePath $sig -AssetName 'NexoraKit-9.9.9.zip' -Modulus $mod -Exponent $exp | Should Be 'ABC123'
    }

    It 'Rejects a tampered SHA256SUMS' {
        $tampered = Join-Path $dir 'SHA256SUMS.tampered'
        'evil999  NexoraKit-9.9.9.zip' | Set-Content -LiteralPath $tampered -Encoding ASCII
        Test-ReleaseSignature -DataPath $tampered -SignaturePath $sig -Modulus $mod -Exponent $exp | Should Be $false
        { Get-VerifiedReleaseHash -SumsPath $tampered -SignaturePath $sig -AssetName 'NexoraKit-9.9.9.zip' -Modulus $mod -Exponent $exp } | Should Throw
    }

    It 'Rejects a signature from a different key' {
        $other = New-Object System.Security.Cryptography.RSACng 3072
        $otherMod = [Convert]::ToBase64String($other.ExportParameters($false).Modulus)
        Test-ReleaseSignature -DataPath $sums -SignaturePath $sig -Modulus $otherMod -Exponent $exp | Should Be $false
        $other.Dispose()
    }

    It 'Throws when a configured key is present but the signature file is missing' {
        { Get-VerifiedReleaseHash -SumsPath $sums -SignaturePath $null -AssetName 'NexoraKit-9.9.9.zip' -Modulus $mod -Exponent $exp } | Should Throw
    }

    It 'Does not match a different asset whose name contains the requested name' {
        'aaa  NexoraKit-9.9.9.zip.old' | Set-Content -LiteralPath $sums -Encoding ASCII
        { Get-VerifiedReleaseHash -SumsPath $sums -SignaturePath $null -AssetName 'NexoraKit-9.9.9.zip' -Modulus 'REPLACE_WITH_X' -WarningAction SilentlyContinue } | Should Throw
    }

    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    $rsa.Dispose()
}

Describe 'Secure data folder helpers' {
    It 'Refuses a junction' {
        $base = Join-Path $env:TEMP ('nxk-junc-' + [guid]::NewGuid().ToString('N'))
        $target = Join-Path $env:TEMP ('nxk-target-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $base, $target | Out-Null
        $junction = Join-Path $base 'logs'
        & cmd.exe /c mklink /J "$junction" "$target" | Out-Null
        try {
            { Assert-NoReparsePoint -Path $base } | Should Throw
        } finally {
            & cmd.exe /c rmdir "$junction" | Out-Null
            Remove-Item -LiteralPath $base, $target -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Builds a protected ACL owned by Administrators with Users read-only' {
        $acl = New-NexoraDirectoryAcl
        $acl.AreAccessRulesProtected | Should Be $true
        $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value | Should Be 'S-1-5-32-544'
        $usersRule = $acl.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq 'S-1-5-32-545' }
        ($usersRule.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::Write) | Should Be 0
    }
}
