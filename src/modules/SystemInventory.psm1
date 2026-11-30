function Get-InventoryCim {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ClassName, [string]$Namespace = 'root/cimv2', [string]$Filter)

    try {
        $params = @{ ClassName = $ClassName; Namespace = $Namespace; OperationTimeoutSec = 5; ErrorAction = 'Stop' }
        if ($Filter) { $params.Filter = $Filter }
        return @(Get-CimInstance @params)
    } catch {
        if ($null -eq $script:InventoryCimFailed) { $script:InventoryCimFailed = @{} }
        $script:InventoryCimFailed[$ClassName] = $true
        return @()
    }
}

function New-InventorySection {
    [CmdletBinding()]
    param([object[]]$Items, [string]$Unavailable = 'Windows did not provide this information.')

    if ($Items.Count -eq 0) { return [PSCustomObject]@{ status = 'unavailable'; message = $Unavailable; items = @() } }
    return [PSCustomObject]@{ status = 'available'; message = ''; items = @($Items) }
}

function Get-NexoraSystemInventory {
    [CmdletBinding()]
    param()

    $script:InventoryCimFailed = @{}
    $os = @(Get-InventoryCim -ClassName 'Win32_OperatingSystem') | Select-Object -First 1
    $computer = @(Get-InventoryCim -ClassName 'Win32_ComputerSystem') | Select-Object -First 1
    $cpu = @(Get-InventoryCim -ClassName 'Win32_Processor')
    $memory = @(Get-InventoryCim -ClassName 'Win32_PhysicalMemory')
    $gpu = @(Get-InventoryCim -ClassName 'Win32_VideoController')
    $disks = @(Get-InventoryCim -ClassName 'Win32_DiskDrive')
    $volumes = @(Get-InventoryCim -ClassName 'Win32_LogicalDisk' -Filter 'DriveType = 3')
    $network = @(Get-InventoryCim -ClassName 'Win32_NetworkAdapter' -Filter 'PhysicalAdapter = TRUE')
    $board = @(Get-InventoryCim -ClassName 'Win32_BaseBoard') | Select-Object -First 1
    $bios = @(Get-InventoryCim -ClassName 'Win32_BIOS') | Select-Object -First 1
    $battery = @(Get-InventoryCim -ClassName 'Win32_Battery')
    $plans = @(Get-InventoryCim -ClassName 'Win32_PowerPlan' -Namespace 'root/cimv2/power')
    $problemDevices = @(Get-InventoryCim -ClassName 'Win32_PnPEntity' -Filter 'ConfigManagerErrorCode <> 0')

    $osItems = @()
    if ($os) {
        $uptime = $null
        try { $uptime = [math]::Max(0, [int]((Get-Date) - $os.LastBootUpTime).TotalMinutes) } catch { $uptime = $null }
        $lastBoot = $null
        try { $lastBoot = ([datetime]$os.LastBootUpTime).ToString('yyyy-MM-dd HH:mm') } catch { }
        foreach ($pair in @(
            @('Edition', [string]$os.Caption), @('Version', [string]$os.Version), @('Build', [string]$os.BuildNumber),
            @('Architecture', [string]$os.OSArchitecture), @('Last boot', $lastBoot),
            @('Uptime', $(if ($null -ne $uptime) { '{0} days, {1} hours' -f [math]::Floor($uptime / 1440), [math]::Floor(($uptime % 1440) / 60) } else { $null }))
        )) { $osItems += [PSCustomObject]@{ label = $pair[0]; value = $pair[1] } }
    }

    $cpuItems = @()
    foreach ($item in $cpu) {
        $virtualizationSupported = if ($null -eq $item.VMMonitorModeExtensions) { 'Not reported' } elseif ($item.VMMonitorModeExtensions) { 'Supported' } else { 'Not supported' }
        $virtualizationEnabled = if ($null -eq $item.VirtualizationFirmwareEnabled) { 'Not reported' } elseif ($item.VirtualizationFirmwareEnabled) { 'Enabled' } else { 'Disabled' }
        $cpuItems += [PSCustomObject]@{
            model = [string]$item.Name
            cores = $item.NumberOfCores
            logicalProcessors = $item.NumberOfLogicalProcessors
            virtualizationCapability = $virtualizationSupported
            virtualizationFirmware = $virtualizationEnabled
        }
    }

    $memoryItems = @()
    foreach ($item in $memory) {
        $capacityGb = $null
        try { $capacityGb = [math]::Round(([double]$item.Capacity / 1GB), 1) } catch { }
        $memoryItems += [PSCustomObject]@{ capacityGb = $capacityGb; speedMhz = $item.ConfiguredClockSpeed; formFactor = $item.FormFactor }
    }
    if ($computer -and $computer.TotalPhysicalMemory) {
        $total = [math]::Round(([double]$computer.TotalPhysicalMemory / 1GB), 1)
        $memoryTotal = [PSCustomObject]@{ totalGb = $total; populatedModules = $memoryItems }
    } else { $memoryTotal = [PSCustomObject]@{ totalGb = $null; populatedModules = $memoryItems } }

    $gpuItems = @()
    foreach ($item in $gpu) {
        $memoryGb = $null
        try { if ($item.AdapterRAM) { $memoryGb = [math]::Round(([double]$item.AdapterRAM / 1GB), 1) } } catch { }
        $gpuItems += [PSCustomObject]@{ model = [string]$item.Name; driverVersion = [string]$item.DriverVersion; adapterMemoryGb = $memoryGb }
    }

    $diskItems = @()
    foreach ($item in $disks) {
        $sizeGb = $null
        try { if ($item.Size) { $sizeGb = [math]::Round(([double]$item.Size / 1GB), 1) } } catch { }
        $diskItems += [PSCustomObject]@{ model = [string]$item.Model; sizeGb = $sizeGb; interface = [string]$item.InterfaceType; mediaType = [string]$item.MediaType }
    }
    $volumeItems = @()
    foreach ($item in $volumes) {
        $volumeItems += [PSCustomObject]@{
            drive = [string]$item.DeviceID
            fileSystem = [string]$item.FileSystem
            sizeGb = if ($item.Size) { [math]::Round(([double]$item.Size / 1GB), 1) } else { $null }
            freeGb = if ($item.FreeSpace) { [math]::Round(([double]$item.FreeSpace / 1GB), 1) } else { $null }
        }
    }

    $networkItems = @()
    foreach ($item in $network) {
        if ($null -eq $item.NetConnectionStatus) {
            $link = if ($item.NetEnabled -eq $false) { 'Disabled' } else { 'Status unavailable' }
        } else {
            $link = switch ([int]$item.NetConnectionStatus) {
                0 { 'Disconnected' }
                1 { 'Connecting' }
                2 { 'Connected' }
                4 { 'Hardware not present' }
                5 { 'Disabled' }
                6 { 'Hardware malfunction' }
                7 { 'No link' }
                8 { 'Authenticating' }
                9 { 'Authenticated' }
                10 { 'Authentication failed' }
                11 { 'Invalid address' }
                12 { 'Credentials required' }
                default { 'Status unavailable' }
            }
        }
        $networkItems += [PSCustomObject]@{ name = [string]$item.Name; link = $link; speedMbps = if ($item.Speed) { [math]::Round(([double]$item.Speed / 1000000), 0) } else { $null } }
    }

    $firmwareItems = @()
    if ($computer) {
        if ($computer.Manufacturer) { $firmwareItems += [PSCustomObject]@{ label = 'System manufacturer'; value = [string]$computer.Manufacturer } }
        if ($computer.Model) { $firmwareItems += [PSCustomObject]@{ label = 'System model'; value = [string]$computer.Model } }
    }
    if ($board) {
        if ($board.Manufacturer) { $firmwareItems += [PSCustomObject]@{ label = 'Motherboard'; value = ([string]$board.Manufacturer + ' ' + [string]$board.Product).Trim() } }
    }
    if ($bios) {
        if ($bios.Manufacturer) { $firmwareItems += [PSCustomObject]@{ label = 'Firmware vendor'; value = [string]$bios.Manufacturer } }
        if ($bios.SMBIOSBIOSVersion) { $firmwareItems += [PSCustomObject]@{ label = 'Firmware version'; value = [string]$bios.SMBIOSBIOSVersion } }
    }
    try {
        $firmwareMode = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction Stop).PEFirmwareType
        if ($firmwareMode -eq 2) { $firmwareItems += [PSCustomObject]@{ label = 'Boot mode'; value = 'UEFI' } }
        elseif ($firmwareMode -eq 1) { $firmwareItems += [PSCustomObject]@{ label = 'Boot mode'; value = 'Legacy BIOS' } }
    } catch { }

    $batteryItems = @()
    foreach ($item in $battery) {
        $batteryItems += [PSCustomObject]@{ name = [string]$item.Name; status = [string]$item.Status; estimatedChargeRemaining = $item.EstimatedChargeRemaining }
    }
    $activePlans = @($plans | Where-Object { $_.IsActive -eq $true } | ForEach-Object { [string]$_.ElementName })
    $powerItems = @()
    if ($activePlans.Count -gt 0) { $powerItems += [PSCustomObject]@{ label = 'Active power plan'; value = ($activePlans -join ', ') } }
    $powerItems += $batteryItems | ForEach-Object { [PSCustomObject]@{ label = 'Battery'; value = ('{0} - {1}%' -f $_.status, $_.estimatedChargeRemaining) } }

    $driverItems = @()
    foreach ($item in $problemDevices) {
        $driverItems += [PSCustomObject]@{ device = [string]$item.Name; class = [string]$item.PNPClass; errorCode = $item.ConfigManagerErrorCode }
    }
    if ($problemDevices.Count -eq 0 -and -not $script:InventoryCimFailed['Win32_PnPEntity']) {
        $driverItems += [PSCustomObject]@{ label = 'Problem devices'; value = 'Windows reports no devices with a configuration error.' }
    }

    return [PSCustomObject]@{
        generatedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        sections = [PSCustomObject]@{
            operatingSystem = New-InventorySection -Items $osItems
            processor = New-InventorySection -Items $cpuItems
            memory = if ($computer -or $memoryItems.Count -gt 0) {
                $memoryPartial = $script:InventoryCimFailed['Win32_ComputerSystem'] -or $script:InventoryCimFailed['Win32_PhysicalMemory']
                [PSCustomObject]@{ status = if ($memoryPartial) { 'partial' } else { 'available' }; message = if ($memoryPartial) { 'Some memory details could not be read from Windows.' } else { '' }; items = @($memoryTotal) }
            } else { New-InventorySection -Items @() }
            graphics = New-InventorySection -Items $gpuItems
            storage = if ($diskItems.Count -gt 0 -or $volumeItems.Count -gt 0) {
                $storagePartial = $script:InventoryCimFailed['Win32_DiskDrive'] -or $script:InventoryCimFailed['Win32_LogicalDisk']
                [PSCustomObject]@{ status = if ($storagePartial) { 'partial' } else { 'available' }; message = if ($storagePartial) { 'Some storage details could not be read from Windows.' } else { '' }; items = @([PSCustomObject]@{ disks = $diskItems; volumes = $volumeItems }) }
            } else { New-InventorySection -Items @() }
            network = New-InventorySection -Items $networkItems
            firmware = New-InventorySection -Items $firmwareItems
            powerAndBattery = New-InventorySection -Items $powerItems -Unavailable 'Windows did not report a battery or active power plan.'
            driverHealth = New-InventorySection -Items $driverItems -Unavailable 'Windows did not provide device health information.'
        }
        privacy = [PSCustomObject]@{ localOnly = $true; excluded = @('usernames', 'serial numbers', 'product keys', 'IP and MAC addresses', 'full device identifiers', 'user file paths', 'process command lines') }
    }
}

function Save-NexoraSystemInventory {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([IO.Path]::GetExtension($Path) -ne '.json') { throw 'Choose a file with a .json extension.' }
    $parent = [IO.Path]::GetDirectoryName($Path)
    if (-not $parent -or -not (Test-Path -LiteralPath $parent -PathType Container)) { throw 'Choose an existing folder for the inventory file.' }
    $inventory = Get-NexoraSystemInventory
    $json = ConvertTo-Json -InputObject $inventory -Depth 12
    [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
    return [PSCustomObject]@{ Success = $true; Message = 'System inventory saved locally.' }
}

Export-ModuleMember -Function Get-NexoraSystemInventory, Save-NexoraSystemInventory
