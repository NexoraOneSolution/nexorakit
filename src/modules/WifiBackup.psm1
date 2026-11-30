<#
.SYNOPSIS
    NexoraKit Encrypted Wi-Fi Profile Backup & Restore Module.
.DESCRIPTION
    Exports Windows Wi-Fi profiles (including keys) via netsh, encrypts them
    into a password-protected .nxkwifi file (AES-256-CBC + PBKDF2), and
    immediately deletes all plaintext XML files. Restores by decrypting to a
    temporary folder, importing via netsh, and cleaning up.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Protect-WifiPayload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][byte[]]$PlainBytes,
        [Parameter(Mandatory = $true)][string]$Password
    )

    $salt = New-Object byte[] 16
    $iv   = New-Object byte[] 16
    $rng  = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($salt)
    $rng.GetBytes($iv)
    $rng.Dispose()

    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, 100000)
    $key = $kdf.GetBytes(32)
    $kdf.Dispose()

    $aes = [System.Security.Cryptography.Aes]::Create()
    $aes.KeySize = 256
    $aes.Mode    = [System.Security.Cryptography.CipherMode]::CBC
    $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
    $aes.Key     = $key
    $aes.IV      = $iv

    $enc = $aes.CreateEncryptor()
    $cipher = $enc.TransformFinalBlock($PlainBytes, 0, $PlainBytes.Length)
    $enc.Dispose()
    $aes.Dispose()

    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([System.Text.Encoding]::ASCII.GetBytes('NXKWIFI1'))
    $bw.Write($salt)
    $bw.Write($iv)
    $bw.Write($cipher.Length)
    $bw.Write($cipher)
    $bw.Flush()
    $out = $ms.ToArray()
    $bw.Close()
    $ms.Close()
    return $out
}

function Unprotect-WifiPayload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][byte[]]$EncryptedBytes,
        [Parameter(Mandatory = $true)][string]$Password
    )

    $ms = New-Object System.IO.MemoryStream(, $EncryptedBytes)
    $br = New-Object System.IO.BinaryReader($ms)
    try {
        $magic = [System.Text.Encoding]::ASCII.GetString($br.ReadBytes(8))
        if ($magic -ne 'NXKWIFI1') {
            throw 'Invalid Wi-Fi backup file format.'
        }
        $salt   = $br.ReadBytes(16)
        $iv     = $br.ReadBytes(16)
        $len    = $br.ReadInt32()
        $cipher = $br.ReadBytes($len)

        $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, 100000)
        $key = $kdf.GetBytes(32)
        $kdf.Dispose()

        $aes = [System.Security.Cryptography.Aes]::Create()
        $aes.KeySize = 256
        $aes.Mode    = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key     = $key
        $aes.IV      = $iv

        $dec = $aes.CreateDecryptor()
        $plain = $dec.TransformFinalBlock($cipher, 0, $cipher.Length)
        $dec.Dispose()
        $aes.Dispose()
        return $plain
    } finally {
        $br.Close()
        $ms.Close()
    }
}

function Export-WifiProfilesEncrypted {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$OutputFile,
        [Parameter(Mandatory = $true)][string]$Password
    )

    if ([string]::IsNullOrWhiteSpace($Password) -or $Password.Length -lt 6) {
        return [PSCustomObject]@{ Success = $false; Message = 'Password must be at least 6 characters.' }
    }

    $tmpDir = Join-Path -Path $env:TEMP -ChildPath ("NexoraKit-WifiExp-{0}" -f ([guid]::NewGuid().ToString('N')))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

    try {
        [void](Invoke-NativeTool netsh.exe @('wlan', 'export', 'profile', 'key=clear', "folder=$tmpDir"))
        $xmlFiles = @(Get-ChildItem -LiteralPath $tmpDir -Filter '*.xml' -File)
        if ($xmlFiles.Count -eq 0) {
            return [PSCustomObject]@{ Success = $false; ProfileCount = 0; Message = 'No Wi-Fi profiles found on this PC.' }
        }

        $bundle = New-Object System.Collections.ArrayList
        foreach ($xf in $xmlFiles) {
            [void]$bundle.Add([PSCustomObject]@{
                FileName = $xf.Name
                Xml      = (Get-Content -LiteralPath $xf.FullName -Raw -Encoding UTF8)
            })
        }

        $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes(($bundle | ConvertTo-Json -Depth 4))
        $encrypted = Protect-WifiPayload -PlainBytes $jsonBytes -Password $Password

        $parent = Split-Path -Parent $OutputFile
        if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [IO.File]::WriteAllBytes($OutputFile, $encrypted)

        return [PSCustomObject]@{
            Success      = $true
            ProfileCount = $xmlFiles.Count
            OutputFile   = $OutputFile
            Message      = "Exported and encrypted $($xmlFiles.Count) Wi-Fi profile(s) to $OutputFile"
        }
    } finally {
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Import-WifiProfilesEncrypted {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$BackupFile,
        [Parameter(Mandatory = $true)][string]$Password
    )

    if (-not (Test-Path -LiteralPath $BackupFile -PathType Leaf)) {
        return [PSCustomObject]@{ Success = $false; Message = "Backup file not found: $BackupFile" }
    }

    $tmpDir = Join-Path -Path $env:TEMP -ChildPath ("NexoraKit-WifiImp-{0}" -f ([guid]::NewGuid().ToString('N')))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

    try {
        $encBytes = [IO.File]::ReadAllBytes($BackupFile)
        $plainBytes = Unprotect-WifiPayload -EncryptedBytes $encBytes -Password $Password
        $profiles = [System.Text.Encoding]::UTF8.GetString($plainBytes) | ConvertFrom-Json

        $imported = 0
        foreach ($p in $profiles) {
            $xmlPath = Join-Path -Path $tmpDir -ChildPath $p.FileName
            $p.Xml | Set-Content -LiteralPath $xmlPath -Encoding UTF8
            [void](Invoke-NativeTool netsh.exe @('wlan', 'add', 'profile', "filename=$xmlPath"))
            if ($LASTEXITCODE -eq 0) { $imported++ }
        }

        return [PSCustomObject]@{
            Success      = $true
            ProfileCount = $imported
            Message      = "Imported $imported Wi-Fi profile(s) from $BackupFile"
        }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "Failed to decrypt or import Wi-Fi backup: $($_.Exception.Message)" }
    } finally {
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Export-ModuleMember -Function @(
    'Protect-WifiPayload',
    'Unprotect-WifiPayload',
    'Export-WifiProfilesEncrypted',
    'Import-WifiProfilesEncrypted'
)
