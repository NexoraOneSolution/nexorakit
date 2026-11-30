$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Install.psm1') -Force

Describe 'Install Engine Module' {
    It 'Get-AppCatalog filters by OS, category, and search' {
        $winApps = Get-AppCatalog -RootPath $root -OSFamily 'windows'
        $winApps.Count | Should BeGreaterThan 70

        $browsers = Get-AppCatalog -RootPath $root -OSFamily 'windows' -Category 'Browsers'
        $browsers.Count | Should BeGreaterThan 4

        $search = Get-AppCatalog -RootPath $root -OSFamily 'windows' -Search '7-Zip'
        @($search | Where-Object { $_.id -eq '7zip' }).Count | Should Be 1
    }

    It 'Get-BuiltInPresets returns all 6 presets' {
        $presets = Get-BuiltInPresets -RootPath $root
        $presets.Count | Should Be 6
    }

    It 'Get-PresetApps resolves Office and IT Technician presets' {
        $office = Get-PresetApps -PresetName 'Office' -RootPath $root -OSFamily 'windows'
        @($office | Where-Object { $_.id -eq 'libreoffice' }).Count | Should Be 1

        $it = Get-PresetApps -PresetName 'it-technician' -RootPath $root -OSFamily 'windows'
        @($it | Where-Object { $_.id -eq 'sysinternals' }).Count | Should Be 1
    }

    It 'Export-CustomPreset and Import-CustomPreset round-trip cleanly' {
        $tmp = Join-Path $env:TEMP 'nexorakit-test-preset.json'
        try {
            Export-CustomPreset -Path $tmp -Name 'Test Pack' -AppIds @('7zip', 'git') | Out-Null
            $loaded = Import-CustomPreset -Path $tmp -RootPath $root -OSFamily 'windows'
            $loaded.Count | Should Be 2
        } finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
        }
    }

    It 'Test-OfficialDomainUrl validates vendor domains and rejects mirrors or HTTP' {
        Test-OfficialDomainUrl -Url 'https://www.7-zip.org/a/7z2409-x64.exe' -OfficialDomain '7-zip.org' | Should Be $true
        Test-OfficialDomainUrl -Url 'https://dl.google.com/chrome/setup.exe' -OfficialDomain 'dl.google.com' | Should Be $true
        Test-OfficialDomainUrl -Url 'http://www.7-zip.org/a/7z2409-x64.exe' -OfficialDomain '7-zip.org' | Should Be $false
        Test-OfficialDomainUrl -Url 'https://evil-mirror.example.com/7z.exe' -OfficialDomain '7-zip.org' | Should Be $false
    }

    It 'Test-DownloadIntegrity verifies SHA256 hashes accurately' {
        $tmpFile = Join-Path $env:TEMP 'nexorakit-hash-test.txt'
        try {
            [IO.File]::WriteAllText($tmpFile, 'NexoraKit')
            $expected = (Get-FileHash -LiteralPath $tmpFile -Algorithm SHA256).Hash

            $ok = Test-DownloadIntegrity -FilePath $tmpFile -ExpectedSha256 $expected
            $ok.Valid | Should Be $true
            $ok.Method | Should Be 'SHA256'

            $bad = Test-DownloadIntegrity -FilePath $tmpFile -ExpectedSha256 ('0' * 64)
            $bad.Valid | Should Be $false
        } finally {
            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force }
        }
    }

    It 'Returns mocked install queue results safely in Windows PowerShell 5.1' {
        Mock Install-WingetIfMissing -ModuleName Install { return $true }
        Mock Install-SingleApp -ModuleName Install {
            param($App, $Force)
            [PSCustomObject]@{
                Id = $App.id
                Name = $App.name
                Status = 'OK'
                Message = 'Mock install complete'
                Method = 'Mock'
                DurationSeconds = 0
            }
        }

        $app = Get-AppCatalog -RootPath $root -OSFamily 'windows' |
            Where-Object { $_.id -eq '7zip' } |
            Select-Object -First 1
        $results = Invoke-AppInstallQueue -Apps @($app) -OnProgress { param($idx, $total, $item, $status, $result) }

        @($results).Count | Should Be 1
        $results[0].Id | Should Be '7zip'
        $results[0].Status | Should Be 'OK'
        Assert-MockCalled Install-SingleApp -ModuleName Install -Times 1 -Exactly
    }
}
