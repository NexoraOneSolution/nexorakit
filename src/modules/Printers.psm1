<#
.SYNOPSIS
    NexoraKit Printer Management & Maintenance Module.
.DESCRIPTION
    Lists installed printers, queue lengths, status, default flag, ink/toner
    levels when reported, and provides safe allowlisted actions: clear stuck
    queue, print test page, set default printer, inspect local diagnostics,
    open driver maintenance controls, and link to official support.
#>

$script:NativeMod = Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1'
if (Test-Path -LiteralPath $script:NativeMod) {
    Import-Module $script:NativeMod -Force -WarningAction SilentlyContinue
}

function Get-PrinterBrandUtility {
    [CmdletBinding()]
    param([string]$PrinterName, [string]$DriverName)

    $combined = "$PrinterName $DriverName"
    if ($combined -match 'Epson') {
        return [PSCustomObject]@{ Brand = 'Epson'; Url = 'https://epson.com/Support/sl/s' }
    }
    if ($combined -match 'Canon') {
        return [PSCustomObject]@{ Brand = 'Canon'; Url = 'https://www.usa.canon.com/support' }
    }
    if ($combined -match '\bHP\b|Hewlett') {
        return [PSCustomObject]@{ Brand = 'HP'; Url = 'https://support.hp.com/drivers/printers' }
    }
    if ($combined -match 'Brother') {
        return [PSCustomObject]@{ Brand = 'Brother'; Url = 'https://support.brother.com/' }
    }
    if ($combined -match 'Microsoft Print to PDF|Microsoft XPS|OneNote|Fax') { return $null }
    return [PSCustomObject]@{ Brand = 'Windows printer help'; Url = 'https://support.microsoft.com/windows' }
}

function Get-PrinterStatusText {
    [CmdletBinding()]
    param($StatusValue)

    $s = [string]$StatusValue
    if ([string]::IsNullOrWhiteSpace($s)) { return 'Unknown' }
    return $s
}

function Get-PrinterInventory {
    [CmdletBinding()]
    param()

    $items = New-Object System.Collections.ArrayList
    $printers = @()
    try {
        $printers = @(Get-Printer -ErrorAction Stop)
    } catch {
        return @()
    }

    $defaultName = ''
    try {
        $cimDefault = Get-CimInstance -ClassName Win32_Printer -Filter 'Default=True' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cimDefault) { $defaultName = $cimDefault.Name }
    } catch { Write-Verbose 'Default printer query skipped' }

    foreach ($p in $printers) {
        $qLen = 0
        try {
            $jobs = @(Get-PrintJob -PrinterName $p.Name -ErrorAction SilentlyContinue)
            $qLen = $jobs.Count
        } catch { $qLen = 0 }

        $brand = Get-PrinterBrandUtility -PrinterName $p.Name -DriverName $p.DriverName

        [void]$items.Add([PSCustomObject]@{
            Name        = $p.Name
            DriverName  = $p.DriverName
            PortName    = $p.PortName
            Status      = (Get-PrinterStatusText -StatusValue $p.PrinterStatus)
            IsDefault   = ($p.Name -eq $defaultName)
            QueueLength = $qLen
            InkLevels   = @()
            BrandName   = if ($brand) { $brand.Brand } else { '' }
            BrandUrl    = if ($brand) { $brand.Url } else { '' }
        })
    }

    return @($items)
}

function Get-PrinterDiagnostics {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PrinterName)

    $printer = Get-Printer -Name $PrinterName -ErrorAction Stop | Select-Object -First 1
    if ($null -eq $printer) { throw "Printer not found: $PrinterName" }

    $jobs = @(Get-PrintJob -PrinterName $PrinterName -ErrorAction Stop)
    $spooler = Get-Service -Name 'Spooler' -ErrorAction Stop
    $statusText = Get-PrinterStatusText -StatusValue $printer.PrinterStatus
    $offlineProperty = $printer.PSObject.Properties['WorkOffline']
    $pausedProperty = $printer.PSObject.Properties['Paused']
    $isOffline = if ($offlineProperty) { [bool]$offlineProperty.Value } else { $false }
    $isPaused = if ($pausedProperty) { [bool]$pausedProperty.Value } else { $false }
    $reportedProblem = $statusText -match 'Offline|Stopped|Error|PaperOut|PaperJam|NoToner|UserIntervention'

    $printerState = 'OK'
    $printerMessage = "Windows reports printer status: $statusText."
    if ($isOffline -or $isPaused -or $reportedProblem) {
        $printerState = 'Warning'
        if ($isOffline) { $printerMessage += ' Windows marks this printer offline.' }
        if ($isPaused) { $printerMessage += ' Printing is paused.' }
    } elseif ($statusText -eq 'Unknown') {
        $printerState = 'Unknown'
        $printerMessage = 'Windows did not report a printer status.'
    }

    $driverName = [string]$printer.DriverName
    $portName = [string]$printer.PortName
    $driverState = if ($driverName -and $portName) { 'OK' } else { 'Warning' }
    $driverMessage = if ($driverName -and $portName) {
        "Driver: $driverName; port: $portName."
    } else {
        'Windows did not report both the printer driver and port.'
    }

    return [PSCustomObject]@{
        PrinterName = $PrinterName
        Checks = @(
            [PSCustomObject]@{ Id = 'printer'; Name = 'Connection / printer status'; Status = $printerState; Message = $printerMessage }
            [PSCustomObject]@{
                Id = 'queue'
                Name = 'Print queue'
                Status = if ($jobs.Count -gt 0) { 'Warning' } else { 'OK' }
                Message = if ($jobs.Count -gt 0) { "$($jobs.Count) pending print job(s)." } else { 'No pending print jobs.' }
            }
            [PSCustomObject]@{
                Id = 'spooler'
                Name = 'Print spooler'
                Status = if ($spooler.Status -eq 'Running') { 'OK' } else { 'Error' }
                Message = "Print Spooler service is $($spooler.Status)."
            }
            [PSCustomObject]@{ Id = 'driver'; Name = 'Driver and port'; Status = $driverState; Message = $driverMessage }
        )
    }
}

function Test-ValidPrinterName {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PrinterName)

    if ([string]::IsNullOrWhiteSpace($PrinterName)) { return $false }
    try {
        $found = Get-Printer -Name $PrinterName -ErrorAction SilentlyContinue
        return ($null -ne $found)
    } catch {
        return $false
    }
}

function Clear-PrinterQueue {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PrinterName)

    if (-not (Test-ValidPrinterName -PrinterName $PrinterName)) {
        return [PSCustomObject]@{ Success = $false; Message = "Printer not found: $PrinterName" }
    }

    try {
        $jobs = @(Get-PrintJob -PrinterName $PrinterName -ErrorAction SilentlyContinue)
        $count = $jobs.Count
        foreach ($j in $jobs) {
            Remove-PrintJob -InputObject $j -ErrorAction Stop
        }
        return [PSCustomObject]@{ Success = $true; Message = "Cleared $count print job(s) from '$PrinterName'." }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "Failed to clear queue for '$PrinterName': $($_.Exception.Message)" }
    }
}

function Send-PrinterTestPage {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PrinterName)

    if (-not (Test-ValidPrinterName -PrinterName $PrinterName)) {
        return [PSCustomObject]@{ Success = $false; Message = "Printer not found: $PrinterName" }
    }

    $r = Invoke-NativeTool -FilePath 'rundll32.exe' -ArgumentList @('printui.dll,PrintUIEntry', '/k', '/n', $PrinterName)
    $ok = ($r.ExitCode -eq 0)
    return [PSCustomObject]@{
        Success = $ok
        Message = if ($ok) { "Sent test page to '$PrinterName'." } else { "Failed to send test page: $($r.Errors -join ' ')" }
    }
}

function Set-DefaultPrinterByName {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PrinterName)

    if (-not (Test-ValidPrinterName -PrinterName $PrinterName)) {
        return [PSCustomObject]@{ Success = $false; Message = "Printer not found: $PrinterName" }
    }

    $r = Invoke-NativeTool -FilePath 'rundll32.exe' -ArgumentList @('printui.dll,PrintUIEntry', '/y', '/n', $PrinterName)
    $ok = ($r.ExitCode -eq 0)
    return [PSCustomObject]@{
        Success = $ok
        Message = if ($ok) { "Set '$PrinterName' as default printer." } else { "Failed to set default printer: $($r.Errors -join ' ')" }
    }
}

function Open-PrinterMaintenanceTab {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PrinterName)

    if (-not (Test-ValidPrinterName -PrinterName $PrinterName)) {
        return [PSCustomObject]@{ Success = $false; Message = "Printer not found: $PrinterName" }
    }

    $r = Invoke-NativeTool -FilePath 'rundll32.exe' -ArgumentList @('printui.dll,PrintUIEntry', '/e', '/n', $PrinterName)
    $ok = ($r.ExitCode -eq 0)
    return [PSCustomObject]@{
        Success = $ok
        Message = if ($ok) { "Opened Maintenance / Preferences for '$PrinterName'." } else { "Failed to open maintenance tab: $($r.Errors -join ' ')" }
    }
}

Export-ModuleMember -Function @(
    'Get-PrinterBrandUtility',
    'Get-PrinterInventory',
    'Get-PrinterDiagnostics',
    'Test-ValidPrinterName',
    'Clear-PrinterQueue',
    'Send-PrinterTestPage',
    'Set-DefaultPrinterByName',
    'Open-PrinterMaintenanceTab'
)
