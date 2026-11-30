<#
.SYNOPSIS
    NexoraKit Driver Backup & Restore Module.
.DESCRIPTION
    Exports third-party drivers via pnputil, restores drivers from a backup
    folder, and opens Windows Update optional driver updates.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Export-DriversBackup {
    [CmdletBinding()]
    param(
        [string]$DestinationFolder
    )

    if (-not $DestinationFolder) {
        $DestinationFolder = Join-Path -Path $env:SystemDrive -ChildPath ("NexoraKit-Drivers-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }

    if (-not (Test-Path -LiteralPath $DestinationFolder)) {
        New-Item -ItemType Directory -Path $DestinationFolder -Force | Out-Null
    }

    [void](Invoke-NativeTool pnputil.exe @('/export-driver', '*', $DestinationFolder))
    $code = $LASTEXITCODE
    $infCount = @(Get-ChildItem -LiteralPath $DestinationFolder -Filter '*.inf' -Recurse -ErrorAction SilentlyContinue).Count

    return [PSCustomObject]@{
        Success     = ($code -eq 0)
        Folder      = $DestinationFolder
        DriverCount = $infCount
        Message     = if ($code -eq 0) { "Exported $infCount driver packages to $DestinationFolder" } else { "pnputil exited with code $code" }
    }
}

function Import-DriversRestore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceFolder
    )

    if (-not (Test-Path -LiteralPath $SourceFolder -PathType Container)) {
        return [PSCustomObject]@{ Success = $false; Message = "Driver backup folder not found: $SourceFolder" }
    }

    $pattern = Join-Path -Path $SourceFolder -ChildPath '*.inf'
    [void](Invoke-NativeTool pnputil.exe @('/add-driver', $pattern, '/subdirs', '/install'))
    $code = $LASTEXITCODE

    return [PSCustomObject]@{
        Success = ($code -eq 0 -or $code -eq 3010)
        Message = if ($code -eq 0 -or $code -eq 3010) { "Drivers restored from $SourceFolder" } else { "pnputil exited with code $code" }
    }
}

function Open-OptionalDriverUpdates {
    [CmdletBinding()]
    param()

    Start-Process 'ms-settings:windowsupdate-optionalupdates'
    return [PSCustomObject]@{ Success = $true; Message = 'Opened Windows Update Optional Updates.' }
}

function Get-DriverProblemGuidance {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][int]$Code)

    switch ($Code) {
        10 { return [PSCustomObject]@{ Cause = 'Windows cannot start this device.'; Fix = 'Find a compatible driver update, or reinstall the current driver.' } }
        22 { return [PSCustomObject]@{ Cause = 'This device is disabled.'; Fix = 'Enable the device in Device Manager, then scan for hardware changes.' } }
        28 { return [PSCustomObject]@{ Cause = 'No driver is installed for this device.'; Fix = 'Find and install a compatible driver update.' } }
        43 { return [PSCustomObject]@{ Cause = 'Windows stopped this device because it reported a problem.'; Fix = 'Find a driver update, then restart the PC if the issue remains.' } }
        default { return [PSCustomObject]@{ Cause = "Windows reported device error $Code."; Fix = 'Check the device in Device Manager and install a compatible driver if available.' } }
    }
}

function Get-NexoraDriverInventory {
    [CmdletBinding()]
    param()

    $entities = @{}
    foreach ($entity in (Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction Stop)) {
        if ($entity.PNPDeviceID) { $entities[[string]$entity.PNPDeviceID] = $entity }
    }
    return @(Get-CimInstance -ClassName Win32_PnPSignedDriver -ErrorAction Stop | ForEach-Object {
        $entity = $entities[[string]$_.DeviceID]
        [PSCustomObject]@{
            id = [string]$_.DeviceID
            device = [string]$_.DeviceName
            class = [string]$_.DeviceClass
            provider = [string]$_.DriverProviderName
            version = [string]$_.DriverVersion
            date = if ($_.DriverDate) { ([datetime]$_.DriverDate).ToString('yyyy-MM-dd') } else { '' }
            signed = [bool]$_.IsSigned
            problemCode = if ($entity) { [int]$entity.ConfigManagerErrorCode } else { 0 }
        }
    } | Sort-Object device)
}

function Get-NexoraDriverProblems {
    [CmdletBinding()]
    param()

    return @(Get-CimInstance -ClassName Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' -ErrorAction Stop | ForEach-Object {
        $code = [int]$_.ConfigManagerErrorCode
        $guidance = Get-DriverProblemGuidance -Code $code
        [PSCustomObject]@{
            id = [string]$_.PNPDeviceID
            device = [string]$_.Name
            class = [string]$_.PNPClass
            code = $code
            cause = $guidance.Cause
            fix = $guidance.Fix
        }
    } | Sort-Object device)
}

function Get-NexoraDriverUpdates {
    [CmdletBinding()]
    param()

    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $result = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
    $updates = @()
    for ($i = 0; $i -lt $result.Updates.Count; $i++) {
        $update = $result.Updates.Item($i)
        $updates += [PSCustomObject]@{
            id = ([string]$update.Identity.UpdateID).ToLowerInvariant()
            title = [string]$update.Title
            device = [string]$update.DriverModel
            provider = [string]$update.DriverManufacturer
            version = [string]$update.DriverVersion
            date = if ($update.DriverVerDate) { ([datetime]$update.DriverVerDate).ToString('yyyy-MM-dd') } else { '' }
        }
    }
    return $updates
}

function Install-NexoraDriverUpdates {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string[]]$Ids)

    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $search = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
    $available = @{}
    for ($i = 0; $i -lt $search.Updates.Count; $i++) {
        $update = $search.Updates.Item($i)
        $available[([string]$update.Identity.UpdateID).ToLowerInvariant()] = $update
    }
    foreach ($id in $Ids) {
        if (-not $available.ContainsKey($id.ToLowerInvariant())) { throw 'A selected driver update is no longer available. Scan for updates again.' }
    }

    $messages = @(); $failures = 0; $rebootRequired = $false
    foreach ($id in $Ids) {
        $update = $available[$id.ToLowerInvariant()]
        try {
            if (-not $update.EulaAccepted) { $update.AcceptEula() }
            $collection = New-Object -ComObject Microsoft.Update.UpdateColl
            [void]$collection.Add($update)
            $downloader = $session.CreateUpdateDownloader()
            $downloader.Updates = $collection
            $download = $downloader.Download()
            if ($download.ResultCode -ne 2 -and $download.ResultCode -ne 3) { throw "Driver download failed (Windows Update result $($download.ResultCode))." }
            $installer = $session.CreateUpdateInstaller()
            $installer.Updates = $collection
            $installed = $installer.Install()
            $itemResult = $installed.GetUpdateResult(0)
            $success = ($itemResult.ResultCode -eq 2 -or $itemResult.ResultCode -eq 3)
            if ($success) {
                if ($installed.RebootRequired) { $rebootRequired = $true }
                $messages += "Installed $($update.Title)."
            } else {
                $failures++
                $messages += "Failed to install $($update.Title) (Windows Update result $($itemResult.ResultCode))."
            }
        } catch {
            $failures++
            $messages += "Failed to install $($update.Title): $($_.Exception.Message)"
        }
    }
    if ($rebootRequired) { $messages += 'Restart Windows to finish installing driver updates.' }
    return [PSCustomObject]@{ Success = ($failures -eq 0); Message = ($messages -join ' ') }
}

function Invoke-NexoraDriverRescan {
    [CmdletBinding()]
    param()
    $result = Invoke-NativeTool pnputil.exe @('/scan-devices')
    if ($result.ExitCode -ne 0) { return [PSCustomObject]@{ Success = $false; Message = "Device rescan failed (pnputil exit code $($result.ExitCode))." } }
    return [PSCustomObject]@{ Success = $true; Message = 'Windows finished scanning for hardware changes.' }
}

Export-ModuleMember -Function @(
    'Export-DriversBackup',
    'Import-DriversRestore',
    'Open-OptionalDriverUpdates',
    'Get-DriverProblemGuidance',
    'Get-NexoraDriverInventory',
    'Get-NexoraDriverProblems',
    'Get-NexoraDriverUpdates',
    'Install-NexoraDriverUpdates',
    'Invoke-NexoraDriverRescan'
)
