#requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\Install.psm1') -Force -WarningAction SilentlyContinue

Describe 'ISO Library Catalog (catalog/isos.json)' {
    $isosPath = Join-Path -Path $repoRoot -ChildPath 'catalog\isos.json'
    $isos = Get-Content -LiteralPath $isosPath -Raw -Encoding UTF8 | ConvertFrom-Json

    It 'validates via tools/Test-CatalogSchema.ps1 without error' {
        $script = Join-Path -Path $repoRoot -ChildPath 'tools\Test-CatalogSchema.ps1'
        { & $script -RootPath $repoRoot } | Should Not Throw
    }

    It 'does not contain Tiny10 or any unofficial modified Windows ISO' {
        ($isos | Where-Object { $_.id -match 'tiny10' -or $_.name -match 'tiny10' }).Count | Should Be 0
    }

    It 'ensures every downloadPage matches its officialDomain over HTTPS' {
        foreach ($iso in $isos) {
            if ($iso.PSObject.Properties['downloadPage'] -and $iso.downloadPage) {
                (Test-OfficialDomainUrl -Url $iso.downloadPage -OfficialDomain $iso.officialDomain) | Should Be $true
            }
        }
    }

    It 'ensures every checksumPage matches its officialDomain over HTTPS' {
        foreach ($iso in $isos) {
            if ($iso.PSObject.Properties['checksumPage'] -and $iso.checksumPage) {
                (Test-OfficialDomainUrl -Url $iso.checksumPage -OfficialDomain $iso.officialDomain) | Should Be $true
            }
        }
    }

    It 'covers all required OS groups including Windows, Legacy, Tiny11, Rescue, Linux, macOS, and Raspberry Pi' {
        $groups = @($isos | ForEach-Object { $_.group } | Select-Object -Unique)
        foreach ($g in @('windows', 'windows-legacy', 'windows-lite', 'rescue', 'linux', 'macos', 'raspberrypi')) {
            ($groups -contains $g) | Should Be $true
        }
    }
}
