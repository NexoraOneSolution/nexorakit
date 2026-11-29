$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Tweaks.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Cleanup.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Licensing.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Report.psm1') -Force

Describe 'Tweaks & Undo Module' {
    It 'Loads tweaks catalog with protected Store/Calculator/Photos/Terminal apps' {
        $cat = Get-TweaksCatalog -RootPath $root
        $cat.debloatTweaks.Count | Should BeGreaterThan 2
        $cat.privacyTweaks.Count | Should BeGreaterThan 4
        $cat.performanceTweaks.Count | Should BeGreaterThan 2
        $store = $cat.bloatwareApps | Where-Object { $_.id -eq 'Microsoft.WindowsStore' } | Select-Object -First 1
        $store.protected | Should Be $true
    }

    It 'Applies a registry tweak, saves undo state, and reverts cleanly' {
        $testReg = 'HKCU:\Software\NexoraKitTest'
        $testState = Join-Path $env:TEMP 'nexorakit-undo-test.json'
        if (Test-Path -LiteralPath $testState) { Remove-Item -LiteralPath $testState -Force }

        $tweak = [PSCustomObject]@{
            id      = 'unit-test-tweak'
            name    = 'Unit Test Tweak'
            changes = @(
                [PSCustomObject]@{ path = $testReg; name = 'TestDword'; type = 'DWord'; value = 42 }
            )
        }

        try {
            $res = Invoke-ApplyTweak -Tweak $tweak -StatePath $testState -SkipRestorePoint
            $res.Success | Should Be $true
            (Get-ItemProperty -LiteralPath $testReg -Name 'TestDword').TestDword | Should Be 42

            $undo = Invoke-UndoTweak -TweakId 'unit-test-tweak' -StatePath $testState -AdditionalAllowedKeys @("$testReg|TestDword")
            $undo.Success | Should Be $true
            (Get-ItemProperty -LiteralPath $testReg -Name 'TestDword' -ErrorAction SilentlyContinue) | Should Be $null
        } finally {
            if (Test-Path -LiteralPath $testReg) { Remove-Item -LiteralPath $testReg -Recurse -Force }
            if (Test-Path -LiteralPath $testState) { Remove-Item -LiteralPath $testState -Force }
        }
    }

    It 'Blocks undo of a planted state entry that targets a registry path outside the catalog' {
        $testReg = 'HKCU:\Software\NexoraKitTestPlanted'
        $testState = Join-Path $env:TEMP 'nexorakit-undo-planted.json'
        $tweak = [PSCustomObject]@{
            id      = 'unit-test-tweak'
            name    = 'Planted'
            changes = @([PSCustomObject]@{ path = $testReg; name = 'Debugger'; type = 'String'; value = 'x' })
        }
        try {
            Invoke-ApplyTweak -Tweak $tweak -StatePath $testState -SkipRestorePoint | Out-Null
            $undo = Invoke-UndoTweak -TweakId 'unit-test-tweak' -StatePath $testState
            $undo.Success | Should Be $false
            $undo.Message | Should Match 'Blocked undo'
        } finally {
            if (Test-Path -LiteralPath $testReg) { Remove-Item -LiteralPath $testReg -Recurse -Force }
            if (Test-Path -LiteralPath $testState) { Remove-Item -LiteralPath $testState -Force }
        }
    }
}

Describe 'Cleanup Module' {
    It 'Cleans custom temp folder and reports freed MB' {
        $tmpDir = Join-Path $env:TEMP 'nexorakit-cleanup-test'
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $dummy = Join-Path $tmpDir 'big.tmp'
            [IO.File]::WriteAllBytes($dummy, (New-Object byte[] (1MB)))

            $res = @(Invoke-SystemCleanup -CustomTempPaths @($tmpDir))
            $res.Count | Should Be 1
            $res[0].Status | Should Be 'OK'
            $res[0].FreedMB | Should BeGreaterThan 0.9
        } finally {
            if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force }
        }
    }
}

Describe 'Licensing Module (Official Only)' {
    It 'Validates 5x5 product key format' {
        Test-ProductKeyFormat -ProductKey 'ABCDE-12345-FGHIJ-67890-KLMNO' | Should Be $true
        Test-ProductKeyFormat -ProductKey 'INVALID-KEY' | Should Be $false
    }

    It 'Queries Windows license status read-only' {
        $lic = Get-WindowsLicenseStatus
        $lic.Product | Should Not BeNullOrEmpty
        $lic.Status | Should Not BeNullOrEmpty
    }
}

Describe 'System Report Module' {
    It 'Exports branded HTML system report with technician name' {
        $outHtml = Join-Path $env:TEMP 'nexorakit-test-report.html'
        if (Test-Path -LiteralPath $outHtml) { Remove-Item -LiteralPath $outHtml -Force }
        try {
            $res = Export-SystemReportHtml -OutputPath $outHtml -TechnicianName 'Alice Tech'
            $res.Success | Should Be $true
            Test-Path -LiteralPath $outHtml | Should Be $true
            $content = Get-Content -LiteralPath $outHtml -Raw
            ($content -match 'NexoraKit System Report') | Should Be $true
            ($content -match 'Alice Tech') | Should Be $true
        } finally {
            if (Test-Path -LiteralPath $outHtml) { Remove-Item -LiteralPath $outHtml -Force }
        }
    }
}
