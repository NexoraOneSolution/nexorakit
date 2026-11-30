$repoRoot = Split-Path -Parent $PSScriptRoot
$manifestScript = Join-Path -Path $repoRoot -ChildPath 'tools\New-WingetManifest.ps1'
$updaterScript = Join-Path -Path $repoRoot -ChildPath 'tools\Update-WindowsUpdaterMetadata.ps1'
$samplePath = Join-Path -Path $PSScriptRoot -ChildPath 'samples\tauri-latest.json'

Describe 'Winget manifest signing requirements' {
    It 'writes manifests only for a valid installer from the expected publisher' {
        $outDir = Join-Path -Path $TestDrive -ChildPath 'valid-manifest'
        Mock Invoke-WebRequest {
            param($Uri, $OutFile)
            Set-Content -LiteralPath $OutFile -Value 'test installer' -Encoding Ascii
        }
        Mock Get-AuthenticodeSignature {
            [PSCustomObject]@{
                Status = 'Valid'
                SignerCertificate = [PSCustomObject]@{ Subject = 'CN=SignPath Foundation, O=SignPath Foundation' }
            }
        }
        Mock Get-FileHash { [PSCustomObject]@{ Hash = ('A' * 64) } }

        & $manifestScript -Version '1.5.0' -OutDir $outDir -ExpectedPublisher 'SignPath Foundation' | Out-Null

        (Test-Path -LiteralPath (Join-Path $outDir 'NexoraOneSolution.NexoraKit.installer.yaml')) | Should Be $true
    }

    It 'rejects an unsigned installer before writing any manifests' {
        $outDir = Join-Path -Path $TestDrive -ChildPath 'unsigned-manifest'
        Mock Invoke-WebRequest {
            param($Uri, $OutFile)
            Set-Content -LiteralPath $OutFile -Value 'test installer' -Encoding Ascii
        }
        Mock Get-AuthenticodeSignature { [PSCustomObject]@{ Status = 'NotSigned'; SignerCertificate = $null } }

        { & $manifestScript -Version '1.5.0' -OutDir $outDir } | Should Throw
        (Test-Path -LiteralPath $outDir) | Should Be $false
    }

    It 'rejects a valid signature from a publisher other than the configured publisher' {
        $outDir = Join-Path -Path $TestDrive -ChildPath 'wrong-publisher'
        Mock Invoke-WebRequest {
            param($Uri, $OutFile)
            Set-Content -LiteralPath $OutFile -Value 'test installer' -Encoding Ascii
        }
        Mock Get-AuthenticodeSignature {
            [PSCustomObject]@{
                Status = 'Valid'
                SignerCertificate = [PSCustomObject]@{ Subject = 'CN=Unknown Publisher' }
            }
        }

        { & $manifestScript -Version '1.5.0' -OutDir $outDir -ExpectedPublisher 'SignPath Foundation' } | Should Throw
        (Test-Path -LiteralPath $outDir) | Should Be $false
    }
}

Describe 'Windows updater signature replacement' {
    BeforeEach {
        $workDir = Join-Path -Path $TestDrive -ChildPath ('updater-' + [guid]::NewGuid().ToString('N'))
        $signedDir = Join-Path -Path $workDir -ChildPath 'signed'
        New-Item -ItemType Directory -Path $signedDir -Force | Out-Null
        Copy-Item -LiteralPath $samplePath -Destination (Join-Path -Path $workDir -ChildPath 'latest.json')
        Set-Content -LiteralPath (Join-Path $signedDir 'NexoraKit_1.5.0_x64-setup.exe') -Value 'exe' -Encoding Ascii
        Set-Content -LiteralPath (Join-Path $signedDir 'NexoraKit_1.5.0_x64-setup.exe.sig') -Value 'new-nsis-signature' -Encoding Ascii
        Set-Content -LiteralPath (Join-Path $signedDir 'NexoraKit_1.5.0_x64_en-US.msi') -Value 'msi' -Encoding Ascii
        Set-Content -LiteralPath (Join-Path $signedDir 'NexoraKit_1.5.0_x64_en-US.msi.sig') -Value 'new-msi-signature' -Encoding Ascii
    }

    It 'replaces every Windows signature and preserves non-Windows signatures' {
        $metadataPath = Join-Path -Path $workDir -ChildPath 'latest.json'

        & $updaterScript -MetadataPath $metadataPath -SignedDirectory $signedDir | Out-Null
        $updated = Get-Content -LiteralPath $metadataPath -Raw -Encoding UTF8 | ConvertFrom-Json

        $updated.platforms.'windows-x86_64'.signature | Should Be 'new-msi-signature'
        $updated.platforms.'windows-x86_64-msi'.signature | Should Be 'new-msi-signature'
        $updated.platforms.'windows-x86_64-nsis'.signature | Should Be 'new-nsis-signature'
        $updated.platforms.'linux-x86_64'.signature | Should Be 'linux-signature'
    }

    It 'fails if a Windows updater URL does not match a signed installer' {
        $metadataPath = Join-Path -Path $workDir -ChildPath 'latest.json'
        $json = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
        $json.platforms.'windows-x86_64-nsis'.url = 'https://example.invalid/missing.exe'
        $json | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $metadataPath -Encoding UTF8

        { & $updaterScript -MetadataPath $metadataPath -SignedDirectory $signedDir } | Should Throw
    }

    It 'fails when an expected Windows platform is missing' {
        $metadataPath = Join-Path -Path $workDir -ChildPath 'latest.json'
        $json = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
        $json.platforms.PSObject.Properties.Remove('windows-x86_64-nsis')
        $json | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $metadataPath -Encoding UTF8

        { & $updaterScript -MetadataPath $metadataPath -SignedDirectory $signedDir } | Should Throw
    }
}
