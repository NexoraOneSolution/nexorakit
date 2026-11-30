#requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path -Path $repoRoot -ChildPath 'src\modules\SystemInventory.psm1') -Force

Describe 'Read-only system inventory and privacy shaping' {
    It 'returns hardware sections and excludes identifiers and network addresses' {
        Mock Get-CimInstance -ModuleName SystemInventory {
            param($ClassName, $Namespace, $Filter, $OperationTimeoutSec, $ErrorAction)
            switch ($ClassName) {
                'Win32_OperatingSystem' { return [PSCustomObject]@{ Caption = 'Windows Test'; Version = '10.0'; BuildNumber = '26100'; OSArchitecture = '64-bit'; LastBootUpTime = (Get-Date).AddHours(-3); SerialNumber = 'SENSITIVE_SERIAL'; RegisteredUser = 'SENSITIVE_USER' } }
                'Win32_ComputerSystem' { return [PSCustomObject]@{ Manufacturer = 'Nexora'; Model = 'Test PC'; TotalPhysicalMemory = 17179869184; Name = 'SENSITIVE_HOST' } }
                'Win32_Processor' { return [PSCustomObject]@{ Name = 'Example CPU'; NumberOfCores = 8; NumberOfLogicalProcessors = 16; VMMonitorModeExtensions = $true; VirtualizationFirmwareEnabled = $true; ProcessorId = 'SENSITIVE_CPU_ID' } }
                'Win32_PhysicalMemory' { return [PSCustomObject]@{ Capacity = 8589934592; ConfiguredClockSpeed = 3200; FormFactor = 8; SerialNumber = 'SENSITIVE_RAM_SERIAL' } }
                'Win32_VideoController' { return [PSCustomObject]@{ Name = 'Example GPU'; DriverVersion = '1.2'; AdapterRAM = 4294967296; PNPDeviceID = 'SENSITIVE_GPU_ID' } }
                'Win32_DiskDrive' { return [PSCustomObject]@{ Model = 'Example SSD'; Size = 512000000000; InterfaceType = 'NVMe'; SerialNumber = 'SENSITIVE_DISK_SERIAL' } }
                'Win32_LogicalDisk' { return [PSCustomObject]@{ DeviceID = 'C:'; FileSystem = 'NTFS'; Size = 256000000000; FreeSpace = 128000000000; VolumeName = 'SENSITIVE_VOLUME' } }
                'Win32_NetworkAdapter' { return [PSCustomObject]@{ Name = 'Ethernet'; NetEnabled = $true; NetConnectionStatus = 2; Speed = 1000000000; MACAddress = 'SENSITIVE_MAC'; GUID = 'SENSITIVE_GUID' } }
                'Win32_BaseBoard' { return [PSCustomObject]@{ Manufacturer = 'Example'; Product = 'Board'; SerialNumber = 'SENSITIVE_BOARD_SERIAL' } }
                'Win32_BIOS' { return [PSCustomObject]@{ Manufacturer = 'Firmware vendor'; SMBIOSBIOSVersion = '1.0'; SerialNumber = 'SENSITIVE_BIOS_SERIAL' } }
                'Win32_Battery' { return [PSCustomObject]@{ Name = 'Battery'; Status = 'OK'; EstimatedChargeRemaining = 80; DeviceID = 'SENSITIVE_BATTERY_ID' } }
                'Win32_PowerPlan' { return [PSCustomObject]@{ ElementName = 'Balanced'; IsActive = $true; InstanceID = 'SENSITIVE_PLAN_ID' } }
                'Win32_PnPEntity' { return [PSCustomObject]@{ Name = 'Example device'; PNPClass = 'System'; ConfigManagerErrorCode = 0; PNPDeviceID = 'SENSITIVE_DEVICE_ID' } }
            }
        }
        Mock Get-ItemProperty -ModuleName SystemInventory { return [PSCustomObject]@{ PEFirmwareType = 2 } }

        $result = Get-NexoraSystemInventory
        $result.sections.operatingSystem.status | Should Be 'available'
        $result.sections.processor.items[0].logicalProcessors | Should Be 16
        $result.sections.processor.items[0].virtualizationCapability | Should Be 'Supported'
        $result.sections.memory.items[0].populatedModules[0].capacityGb | Should Be 8
        $result.sections.storage.items[0].volumes[0].freeGb | Should Be 119.2
        $result.sections.network.items[0].name | Should Be 'Ethernet'
        $result.sections.network.items[0].link | Should Be 'Connected'
        $result.sections.powerAndBattery.items[0].value | Should Be 'Balanced'
        $result.privacy.localOnly | Should Be $true

        $json = ConvertTo-Json -InputObject $result -Depth 12 -Compress
        $json | Should Not Match 'SENSITIVE_'
        $json | Should Not Match 'MACAddress|SerialNumber|PNPDeviceID|ProcessorId|RegisteredUser|VolumeName'
    }

    It 'marks unavailable data instead of inventing values when CIM providers fail' {
        Mock Get-CimInstance -ModuleName SystemInventory { throw 'provider unavailable' }
        Mock Get-ItemProperty -ModuleName SystemInventory { throw 'registry unavailable' }

        $result = Get-NexoraSystemInventory
        $result.sections.operatingSystem.status | Should Be 'unavailable'
        $result.sections.processor.status | Should Be 'unavailable'
        $result.sections.storage.status | Should Be 'unavailable'
        $result.sections.powerAndBattery.message | Should Match 'did not report'
    }

    It 'marks memory and storage partial when only one contributing provider fails' {
        Mock Get-CimInstance -ModuleName SystemInventory {
            param($ClassName)
            switch ($ClassName) {
                'Win32_ComputerSystem' { return [PSCustomObject]@{ TotalPhysicalMemory = 8589934592 } }
                'Win32_PhysicalMemory' { throw 'memory modules unavailable' }
                'Win32_DiskDrive' { throw 'physical disks unavailable' }
                'Win32_LogicalDisk' { return [PSCustomObject]@{ DeviceID = 'C:'; FileSystem = 'NTFS'; Size = 1000; FreeSpace = 500 } }
                default { return @() }
            }
        }
        Mock Get-ItemProperty -ModuleName SystemInventory { throw 'registry unavailable' }

        $result = Get-NexoraSystemInventory
        $result.sections.memory.status | Should Be 'partial'
        $result.sections.memory.message | Should Match 'Some memory details'
        $result.sections.storage.status | Should Be 'partial'
        $result.sections.storage.message | Should Match 'Some storage details'
        $result.sections.storage.items[0].volumes[0].drive | Should Be 'C:'
    }

    It 'exports a fresh redacted JSON snapshot to an existing local folder only' {
        $testFolder = Join-Path -Path $env:TEMP -ChildPath ('Nexora-SystemInventory-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $testFolder -Force | Out-Null
        try {
            Mock Get-CimInstance -ModuleName SystemInventory { throw 'provider unavailable' }
            Mock Get-ItemProperty -ModuleName SystemInventory { throw 'registry unavailable' }
            $path = Join-Path -Path $testFolder -ChildPath 'inventory.json'
            $saved = Save-NexoraSystemInventory -Path $path
            $saved.Success | Should Be $true
            Test-Path -LiteralPath $path -PathType Leaf | Should Be $true
            $export = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            $export.privacy.localOnly | Should Be $true
            $export.sections.operatingSystem.status | Should Be 'unavailable'
            { Save-NexoraSystemInventory -Path (Join-Path $testFolder 'inventory.txt') } | Should Throw
            { Save-NexoraSystemInventory -Path (Join-Path (Join-Path $testFolder 'missing') 'inventory.json') } | Should Throw
        } finally {
            Remove-Item -LiteralPath $testFolder -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
