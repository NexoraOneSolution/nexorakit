<#
.SYNOPSIS
    NexoraKit Printer Management & Maintenance Module.
.DESCRIPTION
    Lists installed printers, queue lengths, status, default flag, ink/toner
    levels when reported, and provides safe allowlisted actions: clear stuck
    queue, print test page, set default printer, open Maintenance tab, and
    link to official brand utilities (Epson, Canon, HP, Brother).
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
    return $null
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
    'Test-ValidPrinterName',
    'Clear-PrinterQueue',
    'Send-PrinterTestPage',
    'Set-DefaultPrinterByName',
    'Open-PrinterMaintenanceTab'
)
