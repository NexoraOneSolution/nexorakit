$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Native.psm1') -Force
Import-Module (Join-Path $root 'src\modules\AppStore.psm1') -Force

Describe 'App Store inventory and update parsing' {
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

    It 'ignores progress text and malformed rows' {
        $rows = @(ConvertFrom-WingetTable -Lines @('Searching...', 'Name  Id  Version', '----  --  -------', 'No installed package found matching input criteria.'))
        $rows.Count | Should Be 0
    }

}
