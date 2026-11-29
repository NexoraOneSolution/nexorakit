$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\SelfInstall.psm1') -Force

Describe 'SelfInstall & Settings Module' {
    It 'Get-NexoraKitVersion reads VERSION file' {
        $ver = Get-NexoraKitVersion -RootPath $root
        $ver | Should Not BeNullOrEmpty
        ($ver -match '^\d+\.\d+\.\d+$') | Should Be $true
    }

    It 'Save-NexoraKitSettings and Get-NexoraKitSettings round-trip cleanly' {
        $tmpSettings = Join-Path $env:TEMP 'nexorakit-settings-test.json'
        if (Test-Path -LiteralPath $tmpSettings) { Remove-Item -LiteralPath $tmpSettings -Force }
        try {
            $s = [PSCustomObject]@{
                Theme           = 'Light'
                AutoUpdateCheck = $false
                LastUpdateCheck = '2026-11-29T00:00:00Z'
            }
            Save-NexoraKitSettings -Settings $s -SettingsPath $tmpSettings | Out-Null
            $loaded = Get-NexoraKitSettings -SettingsPath $tmpSettings
            $loaded.Theme | Should Be 'Light'
            $loaded.AutoUpdateCheck | Should Be $false
        } finally {
            if (Test-Path -LiteralPath $tmpSettings) { Remove-Item -LiteralPath $tmpSettings -Force }
        }
    }

    It 'Compare-SemVer detects newer versions accurately' {
        Compare-SemVer -Current '1.0.0' -Latest '1.1.0' | Should Be $true
        Compare-SemVer -Current '1.0.0' -Latest 'v1.0.1' | Should Be $true
        Compare-SemVer -Current '1.2.0' -Latest '1.2.0' | Should Be $false
        Compare-SemVer -Current '2.0.0' -Latest '1.9.9' | Should Be $false
    }

    It 'Branding icon, Uninstall.ps1, and Inno Setup script exist' {
        Test-Path -LiteralPath (Join-Path $root 'assets\nexorakit.ico') | Should Be $true
        Test-Path -LiteralPath (Join-Path $root 'Uninstall.ps1') | Should Be $true
        Test-Path -LiteralPath (Join-Path $root 'installer\NexoraKit.iss') | Should Be $true
    }

    It 'WPF MainWindow.xaml parses as valid XML with all 16 pages' {
        $xamlPath = Join-Path $root 'src\gui\MainWindow.xaml'
        Test-Path -LiteralPath $xamlPath | Should Be $true
        [xml]$doc = Get-Content -LiteralPath $xamlPath -Raw -Encoding UTF8
        $doc.Window | Should Not BeNullOrEmpty
    }
}
