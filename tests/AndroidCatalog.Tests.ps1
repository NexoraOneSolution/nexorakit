#requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\Install.psm1') -Force -WarningAction SilentlyContinue

Describe 'Android App Catalog (catalog/android-apps.json)' {
    $catalogPath = Join-Path -Path $repoRoot -ChildPath 'catalog\android-apps.json'
    $apps = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json

    It 'validates via tools/Test-CatalogSchema.ps1 without error' {
        $script = Join-Path -Path $repoRoot -ChildPath 'tools\Test-CatalogSchema.ps1'
        { & $script -RootPath $repoRoot } | Should Not Throw
    }

    It 'includes F-Droid, Termux, and Termux add-ons from official sources' {
        $ids = @($apps | ForEach-Object { $_.id })
        foreach ($req in @('f-droid', 'termux', 'termux-api', 'termux-styling', 'termux-widget')) {
            ($ids -contains $req) | Should Be $true
        }
    }

    It 'uses HTTPS officialDomain URLs and no APK mirror sites' {
        foreach ($app in $apps) {
            (Test-OfficialDomainUrl -Url $app.officialApkUrl -OfficialDomain $app.officialDomain) | Should Be $true
            $app.officialApkUrl | Should Not Match 'apkpure|apkmirror|uptodown|happymod'
        }
    }

    It 'adds at least 20 apps with a valid reason for inclusion' {
        $reasonedApps = @($apps | Where-Object { $_.whyHere })
        (($reasonedApps.Count -ge 20) -and (@($reasonedApps | Where-Object {
            @('notOnPlay', 'playVersionOutdated') -notcontains $_.whyHere -or
            ($_.whyHere -eq 'notOnPlay' -and $_.playId) -or
            ($_.whyHere -eq 'playVersionOutdated' -and -not $_.playId)
        }).Count -eq 0)) | Should Be $true
    }

    It 'matches the bundled Android asset copy' {
        $assetPath = Join-Path -Path $repoRoot -ChildPath 'android\app\src\main\assets\android-apps.json'
        Test-Path -LiteralPath $assetPath -PathType Leaf | Should Be $true
        $h1 = (Get-FileHash -LiteralPath $catalogPath -Algorithm SHA256).Hash
        $h2 = (Get-FileHash -LiteralPath $assetPath -Algorithm SHA256).Hash
        $h1 | Should Be $h2
    }
}
