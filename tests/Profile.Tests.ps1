#requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\Native.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\Tweaks.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\WifiBackup.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\MoreTools.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\SelfInstall.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\Profile.psm1') -Force -WarningAction SilentlyContinue

Describe 'PC Profile (.nkprofile) Export, Inspect, and Import' {
    $testRoot = Join-Path -Path $env:TEMP -ChildPath ("NexoraKit-ProfileTest-{0}" -f ([guid]::NewGuid().ToString('N')))
    $profileDir = Join-Path -Path $testRoot -ChildPath 'MyPC.nkprofile'
    $statePath = Join-Path -Path $testRoot -ChildPath 'undo.json'
    $settingsPath = Join-Path -Path $testRoot -ChildPath 'settings.json'

    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
    '{"tweak-a": {"applied": true}}' | Set-Content -LiteralPath $statePath -Encoding UTF8

    It 'exports a profile with manifest.json and SHA-256 hashes for every part' {
        Mock Invoke-NativeTool -ModuleName Profile {
            param($FilePath, $ArgumentList)
            if ($FilePath -eq 'winget.exe' -and $ArgumentList[0] -eq 'export') {
                $outIdx = [Array]::IndexOf($ArgumentList, '-o')
                if ($outIdx -ge 0 -and ($outIdx + 1) -lt $ArgumentList.Count) {
                    '{"Sources":[]}' | Set-Content -LiteralPath $ArgumentList[$outIdx + 1] -Encoding UTF8
                }
                return [PSCustomObject]@{ ExitCode = 0; Output = @(); Errors = @() }
            }
            return [PSCustomObject]@{ ExitCode = 0; Output = @(); Errors = @() }
        }
        Mock Get-PowerPlanMode -ModuleName Profile { return 'Balanced' }
        Mock Get-CurrentDnsPreset -ModuleName Profile { return 'Cloudflare' }

        $uiSettings = [PSCustomObject]@{
            theme       = 'dark'
            startPage   = 'dashboard'
            hiddenPages = @('usb')
        }

        $res = Export-PCProfile -ProfileDir $profileDir -Settings $uiSettings -StatePath $statePath -SettingsPath $settingsPath
        $res.Success | Should Be $true
        Test-Path -LiteralPath (Join-Path $profileDir 'manifest.json') | Should Be $true
        Test-Path -LiteralPath (Join-Path $profileDir 'tweaks.json') | Should Be $true
        Test-Path -LiteralPath (Join-Path $profileDir 'power.json') | Should Be $true
        Test-Path -LiteralPath (Join-Path $profileDir 'dns.json') | Should Be $true
        Test-Path -LiteralPath (Join-Path $profileDir 'settings.json') | Should Be $true

        $manifest = Get-Content -LiteralPath (Join-Path $profileDir 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $manifest.version | Should Be '1.0'
        $manifest.parts.Count | Should Be 5
    }

    It 'inspects a valid profile and passes SHA-256 verification for all parts' {
        $inspect = Get-PCProfileManifest -ProfileDir $profileDir
        $inspect.valid | Should Be $true
        $inspect.parts.Count | Should Be 5
        foreach ($p in $inspect.parts) {
            $p.valid | Should Be $true
            $p.sha256 | Should Match '^[0-9a-f]{64}$'
        }
    }

    It 'imports only selected parts when profile is valid' {
        $importSettingsPath = Join-Path -Path $testRoot -ChildPath 'imported-settings.json'
        $res = Import-PCProfile -ProfileDir $profileDir -Parts @('settings') -SettingsPath $importSettingsPath
        $res.Success | Should Be $true
        $res.Applied | Should Be @('settings')
        Test-Path -LiteralPath $importSettingsPath | Should Be $true
    }

    It 'rejects a tampered profile file during inspect and import' {
        $tamperDir = Join-Path -Path $testRoot -ChildPath 'Tampered.nkprofile'
        Copy-Item -LiteralPath $profileDir -Destination $tamperDir -Recurse -Force
        '{"mode":"Ultimate"}' | Set-Content -LiteralPath (Join-Path $tamperDir 'power.json') -Encoding UTF8

        $inspect = Get-PCProfileManifest -ProfileDir $tamperDir
        $inspect.valid | Should Be $false
        $inspect.error | Should Match 'SHA-256 mismatch'

        $powerPart = $inspect.parts | Where-Object { $_.id -eq 'power' }
        $powerPart.valid | Should Be $false

        $imp = Import-PCProfile -ProfileDir $tamperDir -Parts @('power')
        $imp.Success | Should Be $false
        $imp.Message | Should Match 'verification failed'
    }

    It 'streams valid manifest JSON via AppBridge.ps1 -Tool profile.inspect' {
        $bridge = Join-Path -Path $repoRoot -ChildPath 'src\AppBridge.ps1'
        $payload = (@{ folder = $profileDir } | ConvertTo-Json -Compress)
        $out = $payload | powershell -NoProfile -ExecutionPolicy Bypass -File $bridge -Tool 'profile.inspect'
        $ev = ($out | Select-Object -First 1) | ConvertFrom-Json
        $ev.type | Should Be 'data'
        $ev.data.valid | Should Be $true
        $ev.data.parts.Count | Should Be 5
    }

    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
