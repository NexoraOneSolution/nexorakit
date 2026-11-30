$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Native.psm1') -Force
Import-Module (Join-Path $root 'src\modules\Printers.psm1') -Force

Describe 'Printers Module' {
    It 'Maps Epson, Canon, HP, and Brother printers to official brand utility URLs' {
        (Get-PrinterBrandUtility -PrinterName 'Epson L3250' -DriverName 'EPSON').Url | Should Match '^https://epson\.com/'
        (Get-PrinterBrandUtility -PrinterName 'Canon PIXMA' -DriverName 'Canon').Url | Should Match '^https://www\.usa\.canon\.com/'
        (Get-PrinterBrandUtility -PrinterName 'HP LaserJet' -DriverName 'HP').Url | Should Match '^https://support\.hp\.com/'
        (Get-PrinterBrandUtility -PrinterName 'Brother HL-L2350DW' -DriverName 'Brother').Url | Should Match '^https://support\.brother\.com/'
        (Get-PrinterBrandUtility -PrinterName 'Microsoft Print to PDF' -DriverName 'Microsoft') | Should Be $null
        (Get-PrinterBrandUtility -PrinterName 'Generic PCL Printer' -DriverName 'Generic PCL').Url | Should Match '^https://support\.microsoft\.com/windows$'
    }

    It 'Reports printer status, pending jobs, spooler, and driver without hiding failures' {
        Mock Get-Printer -ModuleName Printers {
            [PSCustomObject]@{
                Name = 'Office Printer'
                DriverName = 'Vendor Driver'
                PortName = 'USB001'
                PrinterStatus = 'Offline'
                WorkOffline = $true
                Paused = $false
            }
        }
        Mock Get-PrintJob -ModuleName Printers { ,([PSCustomObject]@{ Id = 1 }) }
        Mock Get-Service -ModuleName Printers { [PSCustomObject]@{ Status = 'Stopped' } }

        $diagnostics = Get-PrinterDiagnostics -PrinterName 'Office Printer'
        ($diagnostics.Checks | Where-Object { $_.Id -eq 'printer' }).Status | Should Be 'Warning'
        ($diagnostics.Checks | Where-Object { $_.Id -eq 'queue' }).Message | Should Be '1 pending print job(s).'
        ($diagnostics.Checks | Where-Object { $_.Id -eq 'spooler' }).Status | Should Be 'Error'
        ($diagnostics.Checks | Where-Object { $_.Id -eq 'driver' }).Status | Should Be 'OK'
    }

    It 'Fails diagnostics clearly when the printer does not exist' {
        Mock Get-Printer -ModuleName Printers { return $null }
        $message = ''
        try { Get-PrinterDiagnostics -PrinterName 'Missing Printer' } catch { $message = $_.Exception.Message }
        $message | Should Match 'Printer not found: Missing Printer'
    }

    It 'Rejects unknown printer names in Test-ValidPrinterName and Clear-PrinterQueue' {
        Test-ValidPrinterName -PrinterName 'NonExistent_Printer_99999' | Should Be $false
        $res = Clear-PrinterQueue -PrinterName 'NonExistent_Printer_99999'
        $res.Success | Should Be $false
    }

    It 'AppBridge printers.list returns a valid data event' {
        $bridge = Join-Path $root 'src\AppBridge.ps1'
        $out = '{}' | powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $bridge -Tool printers.list
        $ev = ($out | Where-Object { $_ -match '^\{' } | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.type -eq 'data' } | Select-Object -First 1)
        $ev | Should Not Be $null
        $ev.step | Should Be 'printers.list'
    }

    It 'AppBridge printers.clearQueue rejects unknown or missing printer name' {
        $bridge = Join-Path $root 'src\AppBridge.ps1'
        $out = '{"name":"NonExistent_Printer_99999"}' | powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $bridge -Tool printers.clearQueue
        $ev = ($out | Where-Object { $_ -match '^\{' } | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.type -eq 'error' } | Select-Object -First 1)
        $ev | Should Not Be $null
    }

    It 'AppBridge printers.diagnostics rejects unknown or missing printer name' {
        $bridge = Join-Path $root 'src\AppBridge.ps1'
        $out = '{"name":"NonExistent_Printer_99999"}' | powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $bridge -Tool printers.diagnostics
        $ev = ($out | Where-Object { $_ -match '^\{' } | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.type -eq 'error' } | Select-Object -First 1)
        $ev | Should Not Be $null
    }

    It 'Calls rundll32 with -ArgumentList for test page, set default, and maintenance' {
        Mock Test-ValidPrinterName -ModuleName Printers { return $true }
        Mock Invoke-NativeTool -ModuleName Printers {
            param($FilePath, $ArgumentList)
            if ($FilePath -eq 'rundll32.exe' -and $ArgumentList[0] -eq 'printui.dll,PrintUIEntry') {
                return [PSCustomObject]@{ ExitCode = 0; Output = @(); Errors = @() }
            }
            return [PSCustomObject]@{ ExitCode = 1; Output = @(); Errors = @('Unexpected call') }
        }

        (Send-PrinterTestPage -PrinterName 'Epson L3250').Success | Should Be $true
        (Set-DefaultPrinterByName -PrinterName 'Epson L3250').Success | Should Be $true
        (Open-PrinterMaintenanceTab -PrinterName 'Epson L3250').Success | Should Be $true
        Assert-MockCalled Invoke-NativeTool -ModuleName Printers -Times 3 -Exactly
    }
}
