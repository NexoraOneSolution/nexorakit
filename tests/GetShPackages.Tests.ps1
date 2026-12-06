$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$getSh = Get-Content -LiteralPath (Join-Path $root 'get.sh') -Raw -Encoding UTF8
$catalog = Get-Content -LiteralPath (Join-Path $root 'catalog\apps.json') -Raw -Encoding UTF8 | ConvertFrom-Json

Describe 'get.sh package map (Linux/macOS)' {
    It 'Matches catalog/apps.json (run tools/Update-GetShPackageMap.ps1 after catalog changes)' {
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Update-GetShPackageMap.ps1') -Root $root -Check 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join ' ') | Should Match 'matches'
    }

    It 'Maps catalog ids to real package names, not the id itself' {
        $getSh | Should Match ([regex]::Escape("'vscode|flatpak') echo 'com.visualstudio.code' ;;"))
        $getSh | Should Match ([regex]::Escape("'python|apt') echo 'python3' ;;"))
        $getSh | Should Match ([regex]::Escape("'libreoffice|pacman') echo 'libreoffice-fresh' ;;"))
    }

    It 'Only uses catalog ids in presets' {
        $ids = @($catalog | ForEach-Object { $_.id })
        $block = [regex]::Match($getSh, '(?s)preset_packages\(\) \{.*?\n\}').Value
        foreach ($m in [regex]::Matches($block, 'echo "([^"]+)"')) {
            foreach ($id in ($m.Groups[1].Value -split ' ')) { $ids -contains $id | Should Be $true }
        }
    }

    It 'Reports apps without a package for this system as Skipped and checks the install result' {
        $getSh | Should Match 'is not available for this system'
        $getSh | Should Match '"Skipped"'
        $getSh | Should Match 'Could not install'
    }
}
