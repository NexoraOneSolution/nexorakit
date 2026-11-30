Import-Module (Join-Path $PSScriptRoot 'Native.psm1') -Force

function Get-PrinterSupplyLevel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSObject]$Printer,
        [PSObject[]]$PrinterProperties = @(),
        [Parameter(Mandatory = $true)]
        [string[]]$PropertyNames
    )

    foreach ($name in $PropertyNames) {
        $property = $Printer.PSObject.Properties[$name]
        $value = if ($null -ne $property) { $property.Value } else { $null }
        if ($null -eq $value) {
            $reported = @($PrinterProperties | Where-Object { $_.PropertyName -ieq $name } | Select-Object -First 1)
            if ($reported.Count) { $value = $reported[0].Value }
        }
        if ($null -eq $value) { continue }
        $level = 0
        $levelText = ([string]$value).Trim().TrimEnd('%')
        if ([int]::TryParse($levelText, [ref]$level) -and $level -ge 0 -and $level -le 100) {
            return $level
        }
    }

    return $null
}

function Get-PrinterStatusText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSObject]$Printer
    )

    if ($Printer.WorkOffline) { return 'Offline' }
    switch ([int]$Printer.PrinterStatus) {
        3 { return 'Idle' }
        4 { return 'Printing' }
        5 { return 'Warming up' }
        6 { return 'Stopped' }
        7 { return 'Offline' }
    }
    if ($Printer.Status) { return [string]$Printer.Status }
    return 'Unknown'
}

function Get-NexoraPrinterList {
    [CmdletBinding()]
    param()

    $printers = @(Get-CimInstance -ClassName Win32_Printer -ErrorAction Stop | Sort-Object -Property Name)
    foreach ($printer in $printers) {
        $jobs = @(Get-PrintJob -PrinterName $printer.Name -ErrorAction Stop)
        $properties = @(Get-PrinterProperty -PrinterName $printer.Name -ErrorAction Stop)
        [PSCustomObject]@{
            name        = [string]$printer.Name
            driverName  = [string]$printer.DriverName
            status      = Get-PrinterStatusText -Printer $printer
            isDefault   = [bool]$printer.Default
            queueLength = $jobs.Count
            inkLevel    = Get-PrinterSupplyLevel -Printer $printer -PrinterProperties $properties -PropertyNames @('InkLevel', 'InkPercent', 'Ink Level')
            tonerLevel  = Get-PrinterSupplyLevel -Printer $printer -PrinterProperties $properties -PropertyNames @('TonerLevel', 'TonerPercent', 'Toner Level')
        }
    }
}

function Get-NexoraPrinterByName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateLength(1, 255)]
        [string]$Name
    )

    $printer = @(Get-CimInstance -ClassName Win32_Printer -ErrorAction Stop | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
    if ($printer.Count -eq 0) { throw "Printer '$Name' was not found." }
    return $printer[0]
}

function Invoke-PrinterCimMethod {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSObject]$Printer,
        [Parameter(Mandatory = $true)]
        [ValidateSet('PrintTestPage', 'SetDefaultPrinter')]
        [string]$MethodName
    )

    return Invoke-CimMethod -InputObject $Printer -MethodName $MethodName -ErrorAction Stop
}

function Invoke-NexoraPrinterAction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('clear-queue', 'print-test-page', 'set-default', 'open-maintenance')]
        [string]$Action,
        [Parameter(Mandatory = $true)]
        [ValidateLength(1, 255)]
        [string]$Name
    )

    $printer = Get-NexoraPrinterByName -Name $Name
    switch ($Action) {
        'clear-queue' {
            $jobs = @(Get-PrintJob -PrinterName $printer.Name -ErrorAction Stop)
            foreach ($job in $jobs) {
                Remove-PrintJob -PrinterName $printer.Name -ID $job.ID -ErrorAction Stop
            }
            return [PSCustomObject]@{
                Success = $true
                Message = if ($jobs.Count) { "Cleared $($jobs.Count) queued print jobs for $($printer.Name)." } else { "No queued print jobs for $($printer.Name)." }
            }
        }
        'print-test-page' {
            $result = Invoke-PrinterCimMethod -Printer $printer -MethodName PrintTestPage
            if ($null -eq $result -or $result.PSObject.Properties.Name -notcontains 'ReturnValue') {
                throw 'Windows did not report whether the test page was printed.'
            }
            if ([int]$result.ReturnValue -ne 0) {
                throw "Windows could not print a test page (status $($result.ReturnValue))."
            }
            return [PSCustomObject]@{ Success = $true; Message = "Sent a test page to $($printer.Name)." }
        }
        'set-default' {
            $result = Invoke-PrinterCimMethod -Printer $printer -MethodName SetDefaultPrinter
            if ($null -eq $result -or $result.PSObject.Properties.Name -notcontains 'ReturnValue') {
                throw 'Windows did not report whether the default printer was changed.'
            }
            if ([int]$result.ReturnValue -ne 0) {
                throw "Windows could not set the default printer (status $($result.ReturnValue))."
            }
            $updated = Get-NexoraPrinterByName -Name $printer.Name
            if (-not $updated.Default) { throw "Windows did not set $($printer.Name) as the default printer." }
            return [PSCustomObject]@{ Success = $true; Message = "$($printer.Name) is now the default printer." }
        }
        'open-maintenance' {
            $result = Invoke-NativeTool 'rundll32.exe' @('printui.dll,PrintUIEntry', '/e', '/n', $printer.Name)
            if ($result.ExitCode -ne 0) {
                $detail = (@($result.Errors) -join ' ').Trim()
                if (-not $detail) { $detail = "Exit code $($result.ExitCode)." }
                throw "Could not open the printer maintenance window. $detail"
            }
            return [PSCustomObject]@{ Success = $true; Message = "Opened printer preferences for $($printer.Name). The maintenance options depend on the installed driver." }
        }
    }
}

Export-ModuleMember -Function @(
    'Get-NexoraPrinterList',
    'Invoke-NexoraPrinterAction'
)
