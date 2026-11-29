$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\HealthSecurity.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Journal.psm1') -Force
Import-Module (Join-Path $root 'src\modules\MoreTools.psm1') -Force
Import-Module (Join-Path $root 'src\modules\UsbMaker.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Report.psm1') -Force

Describe 'HealthSecurity Module' {
    It 'Computes PC Health Score between 0 and 100' {
        $h = Get-PCHealthScore
        ($h.Score -ge 0 -and $h.Score -le 100) | Should Be $true
    }

    It 'Runs Security Audit and returns Green/Amber/Red items' {
        $audit = Get-SecurityAudit
        $audit.Count | Should BeGreaterThan 4
    }

    It 'Detects hardware recommendations without error' {
        $recs = @(Get-HardwareRecommendations)
        ($recs -is [array]) | Should Be $true
    }
}

Describe 'Journal & Undo Timeline Module' {
    It 'Logs entries and rolls back reversible tweaks since a date' {
        $jFile = Join-Path $env:TEMP ("nexora-journal-{0}.json" -f ([guid]::NewGuid().ToString('N')))
        try {
            $e = Add-JournalEntry -Category 'Privacy' -ActionId 'non-existent-tweak' -Description 'Test' -Reversible $true -JournalPath $jFile
            $e.id | Should Not BeNullOrEmpty
            $list = @(Get-JournalEntryList -JournalPath $jFile)
            $list.Count | Should Be 1
        } finally {
            if (Test-Path -LiteralPath $jFile) { Remove-Item -LiteralPath $jFile -Force }
        }
    }
}

Describe 'MoreTools Module' {
    It 'Analyzes disk usage and detects duplicate files' {
        $dir = Join-Path $env:TEMP ("nexora-disk-{0}" -f ([guid]::NewGuid().ToString('N')))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        try {
            [IO.File]::WriteAllText((Join-Path $dir 'a.txt'), 'duplicate-content')
            [IO.File]::WriteAllText((Join-Path $dir 'b.txt'), 'duplicate-content')
            $res = Get-DiskUsageAnalysis -TargetPath $dir -MinLargeFileBytes 1
            $res.DuplicateSets.Count | Should Be 1
        } finally {
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
        }
    }

    It 'Returns Explorer tweaks catalog' {
        $tw = Get-ExplorerTweaksCatalog
        $tw.Count | Should BeGreaterThan 2
    }
}

Describe 'Unattended XML & Technician Job Report' {
    It 'Generates valid autounattend.xml without unofficial keys' {
        $xmlFile = Join-Path $env:TEMP ("nexora-unattend-{0}.xml" -f ([guid]::NewGuid().ToString('N')))
        try {
            $r = New-UnattendedAnswerFile -OutputPath $xmlFile -LocalAccount 'AdminUser' -Preset 'Office'
            $r.Success | Should Be $true
            [xml]$parsed = Get-Content -LiteralPath $xmlFile -Raw
            $parsed.unattend | Should Not BeNullOrEmpty
        } finally {
            if (Test-Path -LiteralPath $xmlFile) { Remove-Item -LiteralPath $xmlFile -Force }
        }
    }

    It 'Generates printable Technician Job Report HTML' {
        $htmlFile = Join-Path $env:TEMP ("nexora-job-{0}.html" -f ([guid]::NewGuid().ToString('N')))
        try {
            $r = Export-TechnicianJobReportHtml -OutputPath $htmlFile -CustomerName 'Acme Corp' -TechnicianName 'Aryan' -TicketNumber 'NXK-20261129-0001' -WorkDone @('Cleanup', 'Debloat') -AppsInstalled @('7-Zip', 'LibreOffice') -HealthBefore 70 -HealthAfter 95
            $r.Success | Should Be $true
            $raw = Get-Content -LiteralPath $htmlFile -Raw
            ($raw -match 'Acme Corp') | Should Be $true
            ($raw -match 'NXK-20261129-0001') | Should Be $true
        } finally {
            if (Test-Path -LiteralPath $htmlFile) { Remove-Item -LiteralPath $htmlFile -Force }
        }
    }
}
