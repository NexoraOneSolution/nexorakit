$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Offline.psm1') -Force

Describe 'Offline Pack & Mode' {
    It 'Test-OfflinePackAvailable detects packages directory' {
        $tmp = Join-Path $env:TEMP ("nexora-off-{0}" -f ([guid]::NewGuid().ToString('N')))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            Test-OfflinePackAvailable -RootPath $tmp | Should Be $false
            New-Item -ItemType Directory -Path (Join-Path $tmp 'packages') -Force | Out-Null
            Test-OfflinePackAvailable -RootPath $tmp | Should Be $true
        } finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        }
    }

    It 'Install-OfflineApp rejects SHA256 mismatch safely' {
        $tmp = Join-Path $env:TEMP ("nexora-off-sha-{0}" -f ([guid]::NewGuid().ToString('N')))
        $appDir = Join-Path $tmp 'packages\7zip'
        New-Item -ItemType Directory -Path $appDir -Force | Out-Null
        try {
            $exe = Join-Path $appDir '7z.exe'
            [IO.File]::WriteAllText($exe, 'dummy')
            $manifest = [PSCustomObject]@{
                version  = '1.0.0'
                packages = @([PSCustomObject]@{
                    id           = '7zip'
                    name         = '7-Zip'
                    relativePath = '7zip\7z.exe'
                    sha256       = ('0' * 64)
                    silentArgs   = '/S'
                })
            }
            $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'packages\offline-manifest.json') -Encoding UTF8

            $res = Install-OfflineApp -AppId '7zip' -AppName '7-Zip' -RootPath $tmp
            $res.Found | Should Be $true
            $res.Success | Should Be $false
            ($res.Message -match 'SHA256 mismatch') | Should Be $true
        } finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        }
    }

    It 'Build-OfflinePack.ps1 -Preset Office -DryRun builds zip with redistributable apps only' {
        $outDir = Join-Path $env:TEMP ("nexora-off-dist-{0}" -f ([guid]::NewGuid().ToString('N')))
        try {
            $res = & (Join-Path $root 'tools\Build-OfflinePack.ps1') -Preset 'Office' -DryRun -OutputDir $outDir
            Test-Path -LiteralPath $res.ZipPath | Should Be $true
            $res.PackageCount | Should BeGreaterThan 0
            $manifest = Get-Content -LiteralPath $res.ManifestPath -Raw | ConvertFrom-Json
            # Chrome & Zoom are redistributable=false, so they must not be in default Office pack
            @($manifest.packages | Where-Object { $_.id -eq 'chrome' -or $_.id -eq 'zoom' }).Count | Should Be 0
            # LibreOffice & 7zip are redistributable=true
            @($manifest.packages | Where-Object { $_.id -eq 'libreoffice' }).Count | Should Be 1
        } finally {
            if (Test-Path -LiteralPath $outDir) { Remove-Item -LiteralPath $outDir -Recurse -Force }
        }
    }
}
