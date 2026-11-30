$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\AppStore.psm1') -Force

Describe 'App Store inventory and update parsing' {
    It 'loads the native tool helper as a module dependency' {
        $command = & (Get-Module AppStore) { Get-Command -Name Invoke-NativeTool -ErrorAction SilentlyContinue }
        $command.Name | Should Be 'Invoke-NativeTool'
    }

    It 'parses winget upgrade table output with names containing spaces' {
        $sample = Get-Content -LiteralPath (Join-Path $here 'samples\winget-updates.txt')
        $rows = @(ConvertFrom-WingetTable -Lines $sample)
        $rows.Count | Should Be 4
        $rows[0].Name | Should Be '7-Zip 24.09 (x64)'
        $rows[0].Id | Should Be '7zip.7zip'
        $rows[0].Version | Should Be '24.09'
        $rows[0].Available | Should Be '25.00'
        $rows[1].Id | Should Be 'Mozilla.Firefox'
        $rows[2].Id | Should Be 'Notepad++.Notepad++'
        $rows[3].Id | Should Be 'Microsoft.VCRedist.2015+.x64'
    }

    It 'parses compact winget columns with names containing spaces' {
        $sample = Get-Content -LiteralPath (Join-Path $here 'samples\winget-updates-compact.txt')
        $rows = @(ConvertFrom-WingetTable -Lines $sample)
        $rows.Count | Should Be 2
        $rows[0].Name | Should Be 'Microsoft Teams'
        $rows[0].Id | Should Be 'Microsoft.Teams'
        $rows[0].Version | Should Be '26288.2004.5269.3420'
        $rows[0].Available | Should Be '26304.1207.5384.858'
        $rows[0].Source | Should Be 'winget'
        $rows[1].Name | Should Be 'Python Launcher'
        $rows[1].Id | Should Be 'Python.Launcher'
    }

    It 'maps installed and update IDs to entries in the root-array catalog' {
        $catalogDir = Join-Path $TestDrive 'catalog'
        New-Item -ItemType Directory -Path $catalogDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $catalogDir 'apps.json') -Value '[{"id":"teams","winget":"Microsoft.Teams"}]' -Encoding UTF8
        $sample = Get-Content -LiteralPath (Join-Path $here 'samples\winget-updates-compact.txt')

        Mock Get-Command -ModuleName AppStore { [PSCustomObject]@{ Name = 'winget.exe' } }
        Mock Get-ItemProperty -ModuleName AppStore { @() }
        Mock Invoke-NativeTool -ModuleName AppStore {
            [PSCustomObject]@{
                ExitCode = 0
                Output = @(
                    'Name            Id              Version              Available           Source',
                    '-------------------------------------------------------------------------------',
                    'Microsoft Teams Microsoft.Teams 26288.2004.5269.3420 26304.1207.5384.858 winget',
                    'Python Launcher Python.Launcher 3.11.9               3.15.2              winget',
                    '2 upgrades available.'
                )
                Errors = @()
            }
        }

        $updates = @(Get-NexoraAppUpdates -RootPath $TestDrive)
        $teamsUpdate = $updates | Where-Object { $_.wingetId -eq 'Microsoft.Teams' }
        $teamsUpdate.catalogId | Should Be 'teams'

        $installed = @(Get-NexoraInstalledApps -RootPath $TestDrive)
        $teamsInstalled = $installed | Where-Object { $_.wingetId -eq 'Microsoft.Teams' }
        $teamsInstalled.catalogId | Should Be 'teams'

        $updateResult = Update-NexoraApps -Ids @('teams') -RootPath $TestDrive
        $updateResult.Success | Should Be $true
    }

    It 'ignores progress text and malformed rows' {
        $rows = @(ConvertFrom-WingetTable -Lines @('Searching...', 'Name  Id  Version', '----  --  -------', 'No installed package found matching input criteria.'))
        $rows.Count | Should Be 0
    }

}
