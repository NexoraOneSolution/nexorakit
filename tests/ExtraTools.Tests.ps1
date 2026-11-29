$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\WifiBackup.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Backup.psm1') -Force
Import-Module (Join-Path $root 'src\modules\UsbMaker.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Detect.psm1') -Force

Describe 'WifiBackup Module' {
    It 'Encrypts and decrypts Wi-Fi payload with AES-256 and rejects wrong password' {
        $plain = [System.Text.Encoding]::UTF8.GetBytes('<WLANProfile><name>NexoraTest</name></WLANProfile>')
        $enc   = Protect-WifiPayload -PlainBytes $plain -Password 'StrongPass123'
        $dec   = Unprotect-WifiPayload -EncryptedBytes $enc -Password 'StrongPass123'
        [System.Text.Encoding]::UTF8.GetString($dec) | Should Be '<WLANProfile><name>NexoraTest</name></WLANProfile>'

        $threw = $false
        try {
            [void](Unprotect-WifiPayload -EncryptedBytes $enc -Password 'WrongPass999')
        } catch {
            $threw = $true
        }
        $threw | Should Be $true
    }
}

Describe 'Backup & PC Migration Module' {
    It 'Creates and restores a verified migration pack' {
        $base = Join-Path $env:TEMP ("nexorakit-mig-test-{0}" -f ([guid]::NewGuid().ToString('N')))
        $srcDocs = Join-Path $base 'src\Documents'
        $dstDocs = Join-Path $base 'dst\Documents'
        $packDir = Join-Path $base 'pack'
        New-Item -ItemType Directory -Path $srcDocs -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $srcDocs 'hello.txt'), 'NexoraKit Migration')

        try {
            $created = New-MigrationPack -DestinationRoot $packDir -Folders @('Documents') -CustomFolderMap @{ 'Documents' = $srcDocs }
            $created.Success | Should Be $true
            Test-Path -LiteralPath $created.ManifestPath | Should Be $true

            $restored = Restore-MigrationPack -PackRoot $packDir -CustomTargetMap @{ 'Documents' = $dstDocs }
            $restored.Success | Should Be $true
            (Get-Content -LiteralPath (Join-Path $dstDocs 'hello.txt') -Raw) | Should Be 'NexoraKit Migration'
        } finally {
            if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
        }
    }
}

Describe 'USB Maker Safety Checks' {
    It 'Aborts when ConfirmDiskNumber does not match DiskNumber' {
        $res = New-WindowsInstallUsb -IsoPath 'C:\fake.iso' -DiskNumber 2 -ConfirmDiskNumber 9
        $res.Success | Should Be $false
        ($res.Message -match 'did not match') | Should Be $true
    }

    It 'Blocks non-USB / system disk numbers (Disk 0)' {
        $tmpIso = Join-Path $env:TEMP 'nexora-fake.iso'
        [IO.File]::WriteAllText($tmpIso, 'iso')
        try {
            $res = New-WindowsInstallUsb -IsoPath $tmpIso -DiskNumber 0 -ConfirmDiskNumber 0
            $res.Success | Should Be $false
        } finally {
            if (Test-Path -LiteralPath $tmpIso) { Remove-Item -LiteralPath $tmpIso -Force }
        }
    }
}

Describe 'Portable USB Mode' {
    It 'Detects portable.flag in root directory' {
        $tmpRoot = Join-Path $env:TEMP ("nexora-portable-{0}" -f ([guid]::NewGuid().ToString('N')))
        New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null
        try {
            Test-PortableUsbMode -RootPath $tmpRoot | Should Be $false
            [IO.File]::WriteAllText((Join-Path $tmpRoot 'portable.flag'), '1')
            Test-PortableUsbMode -RootPath $tmpRoot | Should Be $true
        } finally {
            if (Test-Path -LiteralPath $tmpRoot) { Remove-Item -LiteralPath $tmpRoot -Recurse -Force }
        }
    }
}
