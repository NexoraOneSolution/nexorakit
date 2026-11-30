#requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\Install.psm1') -Force -WarningAction SilentlyContinue

Describe 'ISO Library Catalog (catalog/isos.json)' {
    $isosPath = Join-Path -Path $repoRoot -ChildPath 'catalog\isos.json'
    $isos = Get-Content -LiteralPath $isosPath -Raw -Encoding UTF8 | ConvertFrom-Json

    function Invoke-SchemaWithInvalidIso {
        param(
            [string]$Id,
            [string]$Name,
            [string]$Mode,
            [bool]$Modified
        )

        $tempRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $catalogPath = Join-Path $tempRoot 'catalog'
        $modulePath = Join-Path $tempRoot 'src\modules'
        New-Item -ItemType Directory -Path $catalogPath, $modulePath -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $repoRoot 'catalog\apps.json') -Destination $catalogPath
        Copy-Item -LiteralPath (Join-Path $repoRoot 'src\modules\Install.psm1') -Destination $modulePath
        Copy-Item -LiteralPath (Join-Path $repoRoot 'src\modules\Native.psm1') -Destination $modulePath

        $testIsos = @($isos)
        $invalidIso = [PSCustomObject]@{
            id        = $Id
            name      = $Name
            group     = 'windows'
            writeMode = 'wim-copy'
            minUsbGB  = 8
        }
        if ($Mode) {
            $invalidIso | Add-Member -NotePropertyName mode -NotePropertyValue $Mode
        }
        if ($Modified) {
            $invalidIso | Add-Member -NotePropertyName modified -NotePropertyValue $true
        }
        $testIsos += $invalidIso
        $testIsos | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $catalogPath 'isos.json') -Encoding UTF8

        $schemaScript = Join-Path -Path $repoRoot -ChildPath 'tools\Test-CatalogSchema.ps1'
        & $schemaScript -RootPath $tempRoot
    }

    It 'validates via tools/Test-CatalogSchema.ps1 without error' {
        $script = Join-Path -Path $repoRoot -ChildPath 'tools\Test-CatalogSchema.ps1'
        { & $script -RootPath $repoRoot } | Should Not Throw
    }

    It 'rejects build-yourself and explicitly modified ISO entries' {
        {
            Invoke-SchemaWithInvalidIso -Id 'custom-win' -Name 'Custom Windows image' -Mode 'build-yourself' -Modified $false
        } | Should Throw
        {
            Invoke-SchemaWithInvalidIso -Id 'custom-win' -Name 'Custom Windows image' -Modified $true
        } | Should Throw
    }

    It 'does not contain Tiny10, Tiny11, or marked modified Windows images' {
        ($isos | Where-Object {
            $_.id -match '(?i)tiny\s*1[01]' -or
            $_.name -match '(?i)\btiny\s*1[01]\b' -or
            $_.mode -eq 'build-yourself' -or
            $_.modified -eq $true -or
            $_.isModified -eq $true
        }).Count | Should Be 0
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

    It 'covers all supported OS groups' {
        $groups = @($isos | ForEach-Object { $_.group } | Select-Object -Unique)
        foreach ($g in @('windows', 'windows-legacy', 'rescue', 'linux', 'macos', 'raspberrypi')) {
            ($groups -contains $g) | Should Be $true
        }
    }
}
