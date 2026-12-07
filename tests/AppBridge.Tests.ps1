$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$bridge = Join-Path $root 'src\AppBridge.ps1'
Import-Module (Join-Path $root 'src\modules\Drivers.psm1') -Force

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

    It 'rejects app updates outside the approved catalog' {
        $r = Invoke-Bridge -Tool 'apps.update' -ArgsJson '{"ids":["Not.A.CatalogApp"]}'
        $r.Last.type | Should Be 'error'
        $r.Last.message | Should Match 'not in the approved catalog'
    }

    It 'rejects malformed app update ids' {
        $r = Invoke-Bridge -Tool 'apps.update' -ArgsJson '{"ids":["Firefox; Start-Process calc"]}'
        $r.Last.type | Should Be 'error'
        $r.Last.message | Should Match 'Invalid item id'
    }

    It 'rejects malformed winget ids and ids winget does not list as updatable' {
        $bad = Invoke-Bridge -Tool 'apps.update' -ArgsJson '{"wingetIds":["Foo.Bar & calc"]}'
        $bad.Last.type | Should Be 'error'
        $bad.Last.message | Should Match 'Invalid app id'
        if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
            $r = Invoke-Bridge -Tool 'apps.update' -ArgsJson '{"wingetIds":["Nexora.NotARealPackage"]}'
            $r.Last.type | Should Be 'error'
            $r.Last.message | Should Match 'has no update listed'
        }
    }

    It 'explains winget results in plain words' {
        Import-Module (Join-Path $root 'src\modules\AppStore.psm1') -Force
        Get-WingetUpgradeMessage -Name 'Zoom' -ExitCode 0 | Should Be 'Updated Zoom.'
        Get-WingetUpgradeMessage -Name 'Zoom' -ExitCode -1978335189 | Should Match 'already up to date'
        Get-WingetUpgradeMessage -Name 'Zoom' -ExitCode -1978334975 | Should Match 'Close it'
        Get-WingetUpgradeMessage -Name 'Zoom' -ExitCode 5 | Should Match 'exit code 5'
    }

    It 'rejects malformed Windows Update driver ids before changing the system' {
        $r = Invoke-Bridge -Tool 'drivers.installUpdates' -ArgsJson '{"ids":["{GUID}; Start-Process calc"]}'
        $r.Last.type | Should Be 'error'
        $r.Last.message | Should Match 'Invalid item id'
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

Describe 'Driver problem guidance' {
    It 'provides plain-English causes and fixes for common device codes' {
        foreach ($code in @(10, 22, 28, 43)) {
            $guidance = Get-DriverProblemGuidance -Code $code
            $guidance.Cause | Should Not BeNullOrEmpty
            $guidance.Fix | Should Not BeNullOrEmpty
        }
    }
}
