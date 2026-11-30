$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Install.psm1') -Force

$catalogPath = Join-Path $root 'catalog\apps.json'
$catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json

Describe 'App Catalog (apps.json)' {
    It 'Contains at least 80 applications' {
        $catalog.Count | Should BeGreaterThan 79
    }

    It 'Has no duplicate app IDs' {
        $ids = @($catalog | ForEach-Object { $_.id })
        $unique = @($ids | Select-Object -Unique)
        $unique.Count | Should Be $ids.Count
    }

    It 'Excludes Skype (retired) and includes Signal' {
        @($catalog | Where-Object { $_.id -eq 'skype' -or $_.name -match 'Skype' }).Count | Should Be 0
        @($catalog | Where-Object { $_.id -eq 'signal' }).Count | Should Be 1
    }

    It 'Every app has required fields including officialDomain, publisher, and redistributable' {
        foreach ($app in $catalog) {
            $app.id | Should Not BeNullOrEmpty
            $app.name | Should Not BeNullOrEmpty
            $app.category | Should Not BeNullOrEmpty
            $app.officialDomain | Should Not BeNullOrEmpty
            $app.publisher | Should Not BeNullOrEmpty
            ($app.redistributable -is [bool]) | Should Be $true
            $app.os.Count | Should BeGreaterThan 0
        }
    }

    It 'Every direct download URL matches its officialDomain over HTTPS' {
        foreach ($app in $catalog) {
            if ($app.direct -and $app.direct.url) {
                Test-OfficialDomainUrl -Url $app.direct.url -OfficialDomain $app.officialDomain | Should Be $true
            }
        }
    }

    It 'Every app icon points to a bundled asset' {
        $withIcons = @($catalog | Where-Object { $_.icon })
        $withIcons.Count | Should BeGreaterThan 0
        foreach ($app in $withIcons) {
            $app.icon | Should Match '^icons/[A-Za-z0-9][A-Za-z0-9._-]*\.(png|svg)$'
            Test-Path -LiteralPath (Join-Path $root ('catalog\' + ($app.icon -replace '/', '\'))) | Should Be $true
        }
    }
}

Describe 'Built-in Presets' {
    $expectedPresets = @('basic', 'office', 'developer', 'gamer', 'it-technician', 'student')
    $allIds = @($catalog | ForEach-Object { $_.id })

    foreach ($p in $expectedPresets) {
        It "Preset '$p' exists and references only valid catalog app IDs" {
            $pFile = Join-Path $root "catalog\presets\$p.json"
            Test-Path -LiteralPath $pFile | Should Be $true
            $obj = Get-Content -LiteralPath $pFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $obj.apps.Count | Should BeGreaterThan 0
            foreach ($id in $obj.apps) {
                ($allIds -contains $id) | Should Be $true
            }
        }
    }
}
