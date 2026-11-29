$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Detect.psm1') -Force

Describe 'Detect Module' {
    It 'Get-NormalizedArchitecture returns a known architecture' {
        $arch = Get-NormalizedArchitecture
        @('x64', 'ARM64', 'x86') -contains $arch | Should Be $true
    }

    It 'Get-SupportedOSOptions includes Auto-detect as first option' {
        $opts = Get-SupportedOSOptions
        $opts.Count | Should BeGreaterThan 5
        $opts[0].Key | Should Be 'A'
        $opts[0].Id | Should Be 'auto'
    }

    It 'Get-SystemSummary returns expected properties' {
        $summary = Get-SystemSummary -RootPath $root
        $summary.OSFamily | Should Be 'windows'
        $summary.OSName | Should Not BeNullOrEmpty
        $summary.Build | Should BeGreaterThan 0
        $summary.OfflineMode | Should Be $false
    }

    It 'Resolve-SelectedOS resolves A to detected OS' {
        $summary = Get-SystemSummary -RootPath $root
        $resolved = Resolve-SelectedOS -Choice 'A' -DetectedSummary $summary
        $resolved.Id | Should Be $summary.OSId
        $resolved.IsLocalMatch | Should Be $true
    }

    It 'Resolve-SelectedOS marks Linux choice as non-local on Windows' {
        $summary = Get-SystemSummary -RootPath $root
        $resolved = Resolve-SelectedOS -Choice '4' -DetectedSummary $summary
        $resolved.Id | Should Be 'ubuntu-debian'
        $resolved.Family | Should Be 'linux'
        $resolved.IsLocalMatch | Should Be $false
    }
}
