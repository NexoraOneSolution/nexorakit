$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\UsbMaker.psm1') -Force
$bridge = Join-Path $root 'src\AppBridge.ps1'

function New-TestImage {
    param([int]$Bytes, [string]$Ext = '.img')
    $p = Join-Path $env:TEMP ("nxk-raw-" + [guid]::NewGuid().ToString('N') + $Ext)
    $data = New-Object byte[] $Bytes
    (New-Object System.Random 42).NextBytes($data)
    [IO.File]::WriteAllBytes($p, $data)
    return $p
}

Describe 'Raw image write: copy and verify (no real disks)' {
    It 'copies an odd-sized image, pads to 4 KiB sectors and reports the image SHA-256' {
        $img = New-TestImage -Bytes (4MB + 1234)
        $ms = New-Object System.IO.MemoryStream
        try {
            $r = Copy-ImageToStream -ImagePath $img -Target $ms
            $r.Length | Should Be (4MB + 1234)
            $r.Sha256 | Should Be (Get-FileHash -LiteralPath $img -Algorithm SHA256).Hash
            ($ms.Length % 4096) | Should Be 0
            $ms.Length | Should Be ([math]::Ceiling((4MB + 1234) / 4096) * 4096)
        } finally { $ms.Dispose(); Remove-Item $img -Force }
    }

    It 'verification matches what was written and reports progress for both phases' {
        $img = New-TestImage -Bytes (9MB + 77)
        $ms = New-Object System.IO.MemoryStream
        $script:phases = @{}
        $cb = { param($pct, $phase) $script:phases[$phase] = $pct }
        try {
            $w = Copy-ImageToStream -ImagePath $img -Target $ms -OnProgress $cb
            $ms.Position = 0
            $check = Get-StreamSha256 -Source $ms -Length $w.Length -OnProgress $cb
            $check | Should Be $w.Sha256
            $script:phases['write'] | Should BeGreaterThan 90
            $script:phases['verify'] | Should BeGreaterThan 90
        } finally { $ms.Dispose(); Remove-Item $img -Force }
    }

    It 'detects a corrupted byte on the drive' {
        $img = New-TestImage -Bytes (2MB + 5)
        $ms = New-Object System.IO.MemoryStream
        try {
            $w = Copy-ImageToStream -ImagePath $img -Target $ms
            $buf = $ms.GetBuffer(); $buf[1000] = $buf[1000] -bxor 0xFF
            $ms.Position = 0
            (Get-StreamSha256 -Source $ms -Length $w.Length) | Should Not Be $w.Sha256
        } finally { $ms.Dispose(); Remove-Item $img -Force }
    }
}

Describe 'Raw image write: safety checks' {
    It 'refuses when the typed disk number does not match' {
        $img = New-TestImage -Bytes 4096
        try {
            $r = Write-RawImageToUsb -ImagePath $img -DiskNumber 1 -ConfirmDiskNumber 2
            $r.Success | Should Be $false
            $r.Message | Should Match 'did not match'
        } finally { Remove-Item $img -Force }
    }

    It 'refuses files that are not .iso or .img' {
        $p = Join-Path $env:TEMP ('nxk-raw-' + [guid]::NewGuid().ToString('N') + '.exe')
        Set-Content -LiteralPath $p -Value 'x'
        try { (Write-RawImageToUsb -ImagePath $p -DiskNumber 1 -ConfirmDiskNumber 1).Message | Should Match '\.iso or \.img' }
        finally { Remove-Item $p -Force }
    }

    It 'refuses any disk that is not a removable USB disk (never touches it)' {
        Mock -ModuleName UsbMaker Get-RemovableUsbDisks { @() }
        Mock -ModuleName UsbMaker Clear-Disk { throw 'must not be called' }
        Mock -ModuleName UsbMaker Set-Disk { throw 'must not be called' }
        $img = New-TestImage -Bytes 4096
        try {
            $r = Write-RawImageToUsb -ImagePath $img -DiskNumber 0 -ConfirmDiskNumber 0
            $r.Success | Should Be $false
            $r.Message | Should Match 'not a removable USB disk'
            Assert-MockCalled -ModuleName UsbMaker Clear-Disk -Times 0
            Assert-MockCalled -ModuleName UsbMaker Set-Disk -Times 0
        } finally { Remove-Item $img -Force }
    }
}

Describe 'Bridge: usb.write argument validation' {
    function Invoke-BridgeTool([string]$ArgsJson) {
        $out = $ArgsJson | & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $bridge -Tool 'usb.write' 2>$null
        return (@($out | Where-Object { $_ -match '^\{' } | ForEach-Object { $_ | ConvertFrom-Json }))[-1]
    }

    It 'rejects a mismatched confirmation before touching anything' {
        $img = New-TestImage -Bytes 4096 -Ext '.iso'
        try {
            $ev = Invoke-BridgeTool (@{ iso = $img; disk = 1; confirmDisk = 2 } | ConvertTo-Json -Compress)
            $ev.type | Should Be 'error'
            $ev.message | Should Match 'does not match'
        } finally { Remove-Item $img -Force }
    }

    It 'rejects non-numeric disk numbers and wrong file types' {
        $img = New-TestImage -Bytes 4096 -Ext '.iso'
        try {
            (Invoke-BridgeTool (@{ iso = $img; disk = '1; calc'; confirmDisk = '1; calc' } | ConvertTo-Json -Compress)).message | Should Match 'disk number'
            (Invoke-BridgeTool (@{ iso = 'C:\Windows\win.ini'; disk = 1; confirmDisk = 1 } | ConvertTo-Json -Compress)).message | Should Match '\.iso or \.img'
        } finally { Remove-Item $img -Force }
    }
}
