$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$bridge = Join-Path $root 'src\AppBridge.ps1'

function Invoke-Bridge {
    param([string]$Tool, [string]$ArgsJson = '{}')
    $out = $ArgsJson | & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $bridge -Tool $Tool 2>$null
    $events = @($out | Where-Object { $_ -match '^\{' } | ForEach-Object { $_ | ConvertFrom-Json })
    return [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Events = $events; Last = $events[-1] }
}

Describe 'AppBridge (desktop app -> engine)' {
    It 'returns tweak groups with applied flags' {
        $r = Invoke-Bridge -Tool 'tweaks.list'
        $r.Last.type | Should Be 'data'
        @($r.Last.data.debloat).Count | Should BeGreaterThan 0
        @($r.Last.data.explorer).Count | Should BeGreaterThan 0
        ($r.Last.data.privacy[0].PSObject.Properties.Name -contains 'applied') | Should Be $true
    }

    It 'returns a health overview' {
        $r = Invoke-Bridge -Tool 'health.overview'
        $r.Last.type | Should Be 'data'
        $r.Last.data.health.Score | Should Not BeNullOrEmpty
    }

    It 'returns a read-only printer list' {
        $r = Invoke-Bridge -Tool 'printers.list'
        $r.Last.type | Should Be 'data'
        foreach ($printer in @($r.Last.data)) {
            ($printer.PSObject.Properties.Name -contains 'name') | Should Be $true
            ($printer.PSObject.Properties.Name -contains 'status') | Should Be $true
            ($printer.PSObject.Properties.Name -contains 'isDefault') | Should Be $true
            ($printer.PSObject.Properties.Name -contains 'queueLength') | Should Be $true
        }
    }

    It 'rejects unsupported printer actions before accessing printer names' {
        $r = Invoke-Bridge -Tool 'printers.action' -ArgsJson '{"action":"start-process","name":"Office Printer"}'
        $r.Last.type | Should Be 'error'
        $r.Last.message | Should Match 'invalid format'
    }

    It 'rejects unknown tools' {
        $r = Invoke-Bridge -Tool 'nope'
        $r.ExitCode | Should Be 1
        $r.Last.type | Should Be 'error'
    }

    It 'rejects injected ids' {
        $r = Invoke-Bridge -Tool 'tweaks.apply' -ArgsJson '{"ids":["x; Start-Process calc"]}'
        $r.Last.type | Should Be 'error'
        $r.Last.message | Should Match 'Invalid item id'
    }

    It 'rejects values outside the allowed set' {
        (Invoke-Bridge -Tool 'power.plan' -ArgsJson '{"plan":"High; calc"}').Last.type | Should Be 'error'
        (Invoke-Bridge -Tool 'dns.set' -ArgsJson '{"preset":"8.8.8.8"}').Last.type | Should Be 'error'
        (Invoke-Bridge -Tool 'wu.pause' -ArgsJson '{"days":365}').Last.type | Should Be 'error'
    }

    It 'rejects network and relative paths' {
        (Invoke-Bridge -Tool 'drivers.backup' -ArgsJson '{"folder":"\\\\server\\share"}').Last.message | Should Match 'valid local path'
        (Invoke-Bridge -Tool 'drivers.backup' -ArgsJson '{"folder":"..\\x"}').Last.message | Should Match 'valid local path'
    }

    It 'requires a strong Wi-Fi backup password' {
        $r = Invoke-Bridge -Tool 'wifi.backup' -ArgsJson '{"file":"C:\\Temp\\x.nkwifi","password":"short"}'
        $r.Last.message | Should Match 'at least 8'
    }

    It 'refuses USB creation when the typed disk number does not match' {
        $iso = Join-Path $env:TEMP 'nxk-test.iso'
        Set-Content -LiteralPath $iso -Value 'x'
        try {
            $r = Invoke-Bridge -Tool 'usb.create' -ArgsJson (@{ iso = $iso; disk = 1; confirmDisk = 2 } | ConvertTo-Json -Compress)
            $r.Last.message | Should Match 'does not match'
        } finally { Remove-Item -LiteralPath $iso -Force -ErrorAction SilentlyContinue }
    }

    It 'refuses to remove apps that are not in the removal catalog' {
        $r = Invoke-Bridge -Tool 'bloat.remove' -ArgsJson '{"ids":["Microsoft.WindowsCalculator.Fake"]}'
        @($r.Events | Where-Object { $_.appId -eq 'Microsoft.WindowsCalculator.Fake' -and $_.status -eq 'Failed' }).Count | Should Be 1
    }
}
