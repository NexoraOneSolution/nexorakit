<#
.SYNOPSIS
    Bridge between the NexoraKit desktop app and the engine modules (Windows).
.DESCRIPTION
    Called by the app as:  powershell -File AppBridge.ps1 -Tool <id>
    Arguments arrive as one JSON object on STDIN (never on the command line, so
    secrets such as the Wi-Fi backup password are not visible in process lists).

    Output: one JSON event per line, same shape as Main.ps1 -Json:
      {"type":"progress|result|data|error","step":..,"appId":..,"status":..,"progress":..,"message":..,"data":..}

    Every tool is allowlisted below and validates its own arguments.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[a-z]+(\.[a-zA-Z]+)?$')]
    [string]$Tool
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir    = Split-Path -Parent $ScriptDir
$ModulesDir = Join-Path -Path $ScriptDir -ChildPath 'modules'

foreach ($m in 'Native', 'AppStore', 'SecureData', 'Journal', 'Tweaks', 'Cleanup', 'Repair', 'Drivers', 'Printers', 'Profile', 'WifiBackup', 'Backup', 'UsbMaker', 'Report', 'SystemInventory', 'Licensing', 'HealthSecurity', 'MoreTools') {
    Import-Module (Join-Path -Path $ModulesDir -ChildPath "$m.psm1") -Force -WarningAction SilentlyContinue
}
try { [void](Initialize-NexoraDataDirectory) } catch { Write-Verbose $_.Exception.Message }

# ---------- output ----------
function Send-Event {
    param([string]$Type, [string]$Status = 'OK', [int]$Progress = 0, [string]$Message = '', [string]$AppId = '', $Data = $null)
    $ev = [ordered]@{ type = $Type; step = $Tool; appId = $AppId; status = $Status; progress = $Progress; message = $Message }
    if ($null -ne $Data) { $ev.data = $Data }
    [Console]::Out.WriteLine((ConvertTo-Json -InputObject ([PSCustomObject]$ev) -Depth 8 -Compress))
}

# ---------- arguments ----------
$rawArgs = [Console]::In.ReadToEnd()
$A = if ($rawArgs -and $rawArgs.Trim()) { $rawArgs | ConvertFrom-Json } else { [PSCustomObject]@{} }

function Get-Arg {
    param([string]$Name)
    if ($A.PSObject.Properties.Name -contains $Name) { return $A.$Name }
    return $null
}
function Get-ArgString {
    param([string]$Name, [string]$Pattern, [switch]$Required, [int]$MaxLength = 260)
    $v = Get-Arg $Name
    if ($null -eq $v -or [string]$v -eq '') {
        if ($Required) { throw "Missing argument '$Name'." }
        return $null
    }
    $s = [string]$v
    if ($s.Length -gt $MaxLength) { throw "Argument '$Name' is too long." }
    if ($Pattern -and $s -notmatch $Pattern) { throw "Argument '$Name' has an invalid format." }
    return $s
}
function Get-ArgIds {
    param([string]$Name, [int]$Max = 200)
    $v = @(Get-Arg $Name)
    $ids = @($v | Where-Object { $_ } | ForEach-Object { [string]$_ })
    if ($ids.Count -eq 0) { throw "Choose at least one item." }
    if ($ids.Count -gt $Max) { throw "Too many items." }
    foreach ($i in $ids) { if ($i -notmatch '^[A-Za-z0-9._-]{1,120}$') { throw "Invalid item id '$i'." } }
    return $ids
}
function Get-ArgBool { param([string]$Name) return [bool](Get-Arg $Name) }
function Get-ArgPath {
    # Absolute local path chosen in the OS file dialog; no wildcards, no device or UNC-admin paths.
    param([string]$Name, [switch]$MustExist, [switch]$Folder)
    $p = Get-ArgString $Name -Required -MaxLength 1024
    if ($p -notmatch '^[A-Za-z]:\\' -or $p -match '[\*\?"<>|]' -or $p -match '\\\.\.(\\|$)') { throw "Choose a valid local path for '$Name'." }
    if ($MustExist) {
        $type = if ($Folder) { 'Container' } else { 'Leaf' }
        if (-not (Test-Path -LiteralPath $p -PathType $type)) { throw "Path not found: $p" }
    }
    return $p
}
function Get-ArgPassword {
    param([string]$Name)
    $pw = Get-ArgString $Name -Required -MaxLength 256
    if ($pw.Length -lt 8) { throw 'The password must be at least 8 characters.' }
    return $pw
}

# ---------- catalog helpers ----------
function Get-AllTweaks {
    $cat = Get-TweaksCatalog -RootPath $RootDir
    $groups = [ordered]@{
        debloat     = @($cat.debloatTweaks)
        privacy     = @($cat.privacyTweaks)
        performance = @($cat.performanceTweaks)
        explorer    = @(Get-ExplorerTweaksCatalog)
    }
    return $groups
}
function Find-Tweak {
    param([string]$Id)
    foreach ($g in (Get-AllTweaks).Values) { foreach ($t in $g) { if ($t.id -eq $Id) { return $t } } }
    return $null
}
function Get-ExplorerAllowedKeys {
    @(Get-ExplorerTweaksCatalog | ForEach-Object { foreach ($c in $_.changes) { "$($c.path)|$($c.name)" } })
}
function Invoke-Step {
    # Runs a step, reports a per-item result and never aborts the whole batch.
    param([string]$Id, [string]$Label, [int]$Index, [int]$Total, [scriptblock]$Action)
    $pct = [int][math]::Round(($Index / [math]::Max(1, $Total)) * 100)
    Send-Event -Type 'progress' -Status 'Running' -Progress $pct -AppId $Id -Message "$Label..."
    try {
        $r = & $Action
        $ok = if ($null -ne $r -and $r.PSObject.Properties.Name -contains 'Success') { [bool]$r.Success } else { $true }
        $msg = if ($null -ne $r -and $r.PSObject.Properties.Name -contains 'Message' -and $r.Message) { [string]$r.Message } else { "$Label done" }
        Send-Event -Type 'result' -Status $(if ($ok) { 'OK' } else { 'Failed' }) -Progress ([int][math]::Round((($Index + 1) / [math]::Max(1, $Total)) * 100)) -AppId $Id -Message $msg
        return $ok
    } catch {
        Send-Event -Type 'result' -Status 'Failed' -Progress $pct -AppId $Id -Message $_.Exception.Message
        return $false
    }
}
function Complete-Batch {
    param([bool[]]$Results, [string]$What)
    $failed = @($Results | Where-Object { -not $_ }).Count
    if ($failed -gt 0) { Send-Event -Type 'result' -Status 'Failed' -Progress 100 -Message "$What finished: $failed of $($Results.Count) failed."; exit 1 }
    Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message "$What finished."
}
function New-SafetyRestorePoint {
    Send-Event -Type 'progress' -Status 'Running' -Progress 2 -Message 'Creating a System Restore point first...'
    try { [void](New-NexoraRestorePoint -Description "NexoraKit: $Tool") } catch { Send-Event -Type 'log' -Status 'Warn' -Message 'Restore point skipped (System Protection may be off). Every change can still be undone.' }
}

try {
    switch ($Tool) {
        # ================= queries (return data) =================
        'health.overview' {
            Send-Event -Type 'data' -Data ([PSCustomObject]@{
                health   = Get-PCHealthScore
                security = @(Get-SecurityAudit)
                hardware = @(Get-HardwareRecommendations)
            })
        }
        'tweaks.list' {
            $state = Read-UndoState
            $out = [ordered]@{}
            foreach ($kv in (Get-AllTweaks).GetEnumerator()) {
                $out[$kv.Key] = @($kv.Value | ForEach-Object {
                    [PSCustomObject]@{ id = $_.id; name = $_.name; description = $_.description; applied = $state.ContainsKey($_.id) }
                })
            }
            Send-Event -Type 'data' -Data ([PSCustomObject]$out)
        }
        'bloat.list' {
            Send-Event -Type 'data' -Data @(Get-InstalledBloatware -RootPath $RootDir | Where-Object { $_.Installed } | ForEach-Object {
                [PSCustomObject]@{ id = $_.Id; name = $_.Name; protected = [bool]$_.Protected }
            })
        }
        'startup.list' {
            Send-Event -Type 'data' -Data @(Get-StartupAppsList | ForEach-Object {
                [PSCustomObject]@{ name = $_.Name; scope = $_.Scope; command = $_.Command; enabled = [bool]$_.Enabled }
            })
        }
        'license.status' {
            $office = try { Get-OfficeLicenseStatus } catch { $null }
            Send-Event -Type 'data' -Data ([PSCustomObject]@{ windows = Get-WindowsLicenseStatus; office = $office })
        }
        'usb.list' {
            Send-Event -Type 'data' -Data @(Get-RemovableUsbDisks | ForEach-Object {
                [PSCustomObject]@{ number = $_.Number; name = $_.FriendlyName; sizeGB = $_.SizeGB; partition = $_.Partition }
            })
        }
        'power.current' {
            Send-Event -Type 'data' -Data ([PSCustomObject]@{ plan = (Get-PowerPlanMode) })
        }
        'journal.list' {
            Send-Event -Type 'data' -Data @(Get-JournalEntryList | Where-Object { $_ } | Select-Object -Last 100)
        }
        'apps.installed' {
            Send-Event -Type 'data' -Data @(Get-NexoraInstalledApps -RootPath $RootDir)
        }
        'apps.updates' {
            Send-Event -Type 'data' -Data @(Get-NexoraAppUpdates -RootPath $RootDir)
        }
        'drivers.list' {
            Send-Event -Type 'data' -Data @(Get-NexoraDriverInventory)
        }
        'drivers.problems' {
            Send-Event -Type 'data' -Data @(Get-NexoraDriverProblems)
        }
        'system.inventory' {
            Send-Event -Type 'data' -Data (Get-NexoraSystemInventory)
        }
        'profile.inspect' {
            $folder = Get-ArgPath 'folder' -MustExist -Folder
            Send-Event -Type 'data' -Data (Get-PCProfileManifest -ProfileDir $folder)
        }
        'isos.list' {
            $isosPath = Join-Path -Path $RootDir -ChildPath 'catalog\isos.json'
            $items = if (Test-Path -LiteralPath $isosPath -PathType Leaf) {
                Get-Content -LiteralPath $isosPath -Raw -Encoding UTF8 | ConvertFrom-Json
            } else { @() }
            Send-Event -Type 'data' -Data @($items)
        }

        # ================= debloat / privacy / tweaks =================
        'tweaks.apply' {
            $ids = Get-ArgIds 'ids'
            New-SafetyRestorePoint
            $res = @(); $i = 0
            foreach ($id in $ids) {
                $t = Find-Tweak $id
                if (-not $t) { Send-Event -Type 'result' -Status 'Failed' -AppId $id -Message 'Unknown tweak'; $res += $false; $i++; continue }
                $res += Invoke-Step -Id $id -Label $t.name -Index $i -Total $ids.Count -Action { Invoke-ApplyTweak -Tweak $t -SkipRestorePoint }
                $i++
            }
            Complete-Batch -Results $res -What 'Applying changes'
        }
        'tweaks.undo' {
            $ids = Get-ArgIds 'ids'
            $extra = Get-ExplorerAllowedKeys
            $res = @(); $i = 0
            foreach ($id in $ids) {
                $t = Find-Tweak $id
                $label = if ($t) { "Undo $($t.name)" } else { "Undo $id" }
                $res += Invoke-Step -Id $id -Label $label -Index $i -Total $ids.Count -Action { Invoke-UndoTweak -TweakId $id -AdditionalAllowedKeys $extra }
                $i++
            }
            Complete-Batch -Results $res -What 'Undo'
        }
        'tweaks.set' {
            # One task for a mix of switches the user flipped: turn some on, undo others.
            $on = @(@(Get-Arg 'apply') | Where-Object { $_ } | ForEach-Object { [string]$_ })
            $off = @(@(Get-Arg 'undo') | Where-Object { $_ } | ForEach-Object { [string]$_ })
            if (($on.Count + $off.Count) -eq 0) { throw 'Nothing to change.' }
            foreach ($i in ($on + $off)) { if ($i -notmatch '^[A-Za-z0-9._-]{1,120}$') { throw "Invalid item id '$i'." } }
            if ($on.Count) { New-SafetyRestorePoint }
            $extra = Get-ExplorerAllowedKeys
            $total = $on.Count + $off.Count; $res = @(); $i = 0
            foreach ($id in $on) {
                $t = Find-Tweak $id
                if (-not $t) { Send-Event -Type 'result' -Status 'Failed' -AppId $id -Message 'Unknown tweak'; $res += $false; $i++; continue }
                $res += Invoke-Step -Id $id -Label $t.name -Index $i -Total $total -Action { Invoke-ApplyTweak -Tweak $t -SkipRestorePoint }
                $i++
            }
            foreach ($id in $off) {
                $t = Find-Tweak $id
                $label = if ($t) { "Undo $($t.name)" } else { "Undo $id" }
                $res += Invoke-Step -Id $id -Label $label -Index $i -Total $total -Action { Invoke-UndoTweak -TweakId $id -AdditionalAllowedKeys $extra }
                $i++
            }
            Complete-Batch -Results $res -What 'Changes'
        }
        'tweaks.undoAll' {
            $r = Invoke-UndoAllTweaks
            Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message $(if ($r -and $r.Message) { $r.Message } else { 'All NexoraKit changes were undone.' })
        }
        'bloat.remove' {
            $ids = Get-ArgIds 'ids'
            $allowProtected = Get-ArgBool 'allowProtected'
            $known = @{}
            foreach ($b in (Get-TweaksCatalog -RootPath $RootDir).bloatwareApps) { $known[$b.id] = $b }
            New-SafetyRestorePoint
            $res = @(); $i = 0
            foreach ($id in $ids) {
                $b = $known[$id]
                if (-not $b) { Send-Event -Type 'result' -Status 'Failed' -AppId $id -Message 'Not in the NexoraKit removal list'; $res += $false; $i++; continue }
                if ($b.protected -and -not $allowProtected) { Send-Event -Type 'result' -Status 'Skipped' -AppId $id -Message 'Protected app kept'; $res += $true; $i++; continue }
                $res += Invoke-Step -Id $id -Label "Remove $($b.name)" -Index $i -Total $ids.Count -Action {
                    $r = @(Remove-SelectedBloatware -PackageNames @($id))[0]
                    [PSCustomObject]@{ Success = ($r.Status -ne 'Failed'); Message = $r.Message }
                }
                $i++
            }
            Complete-Batch -Results $res -What 'Removing apps'
        }
        'onedrive.remove' {
            $ok = Invoke-Step -Id 'onedrive' -Label 'Removing OneDrive' -Index 0 -Total 1 -Action { Remove-OneDriveClient }
            Complete-Batch -Results @($ok) -What 'OneDrive removal'
        }
        'apps.update' {
            # Catalog ids, or winget ids that winget lists as updatable (re-checked in Update-NexoraApps).
            $ids = @(Get-Arg 'ids' | Where-Object { $_ } | ForEach-Object { [string]$_ })
            $wingetIds = @(Get-Arg 'wingetIds' | Where-Object { $_ } | ForEach-Object { [string]$_ })
            if (($ids.Count + $wingetIds.Count) -eq 0) { throw 'Choose at least one app to update.' }
            if (($ids.Count + $wingetIds.Count) -gt 200) { throw 'Too many items.' }
            foreach ($i in $ids) { if ($i -notmatch '^[A-Za-z0-9._-]{1,120}$') { throw "Invalid item id '$i'." } }
            foreach ($i in $wingetIds) { if ($i -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,119}$') { throw "Invalid app id '$i'." } }
            Send-Event -Type 'progress' -Status 'Running' -Progress 5 -Message 'Updating with winget...'
            $r = Update-NexoraApps -Ids $ids -WingetIds $wingetIds -RootPath $RootDir
            $batchResults = @()
            $index = 0
            foreach ($item in $r.Results) {
                $status = if ($item.Success) { 'OK' } else { 'Failed' }
                Send-Event -Type 'result' -Status $status -Progress ([int][math]::Round((($index + 1) / [math]::Max(1, $r.Results.Count)) * 100)) -AppId $item.Id -Message $item.Message
                $batchResults += [bool]$item.Success
                $index++
            }
            Complete-Batch -Results $batchResults -What 'App updates'
        }
        'apps.updateAll' {
            Send-Event -Type 'progress' -Status 'Running' -Progress 3 -Message 'Checking which apps have updates...'
            $r = Update-AllNexoraApps -RootPath $RootDir -OnProgress {
                param($i, $total, $name)
                Send-Event -Type 'progress' -Status 'Running' -Progress ([int][math]::Round(5 + ($i / [math]::Max(1, $total)) * 90)) -Message "Updating $name ($($i + 1) of $total)..."
            }
            foreach ($item in $r.Results) {
                Send-Event -Type 'result' -Status $(if ($item.Success) { 'OK' } else { 'Failed' }) -Progress 95 -AppId $item.Id -Message $item.Message
            }
            if ($r.Results.Count -eq 0) { Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message $r.Message }
            else { Complete-Batch -Results @($r.Results | ForEach-Object { [bool]$_.Success }) -What 'App updates' }
        }

        # ================= performance =================
        'power.plan' {
            $plan = Get-ArgString 'plan' -Required -Pattern '^(Saver|Balanced|High|Ultimate)$'
            $ok = Invoke-Step -Id 'power' -Label "Switching to $plan power plan" -Index 0 -Total 1 -Action { Set-PowerPlanMode -Plan $plan }
            Complete-Batch -Results @($ok) -What 'Power plan'
        }
        'startup.disable' {
            $name = Get-ArgString 'name' -Required -MaxLength 200
            $entry = @(Get-StartupAppsList | Where-Object { $_.Name -eq $name }) | Select-Object -First 1
            if (-not $entry) { throw "Startup entry '$name' not found." }
            $ok = Invoke-Step -Id $name -Label "Disabling $name at startup" -Index 0 -Total 1 -Action { Disable-StartupApp -Name $entry.Name -RegistryPath $entry.Path }
            Complete-Batch -Results @($ok) -What 'Startup change'
        }
        'dns.set' {
            $preset = Get-ArgString 'preset' -Required -Pattern '^(Automatic|Cloudflare|Google|Quad9|AdGuard)$'
            $ok = Invoke-Step -Id 'dns' -Label "Setting DNS to $preset" -Index 0 -Total 1 -Action { Set-DnsPreset -Preset $preset }
            Complete-Batch -Results @($ok) -What 'DNS change'
        }
        'wu.pause' {
            $days = [int](Get-Arg 'days')
            if ($days -lt 1 -or $days -gt 35) { throw 'Pause between 1 and 35 days.' }
            $ok = Invoke-Step -Id 'wu' -Label "Pausing Windows Update for $days days" -Index 0 -Total 1 -Action { Set-WindowsUpdatePause -Days $days }
            Complete-Batch -Results @($ok) -What 'Windows Update'
        }
        'wu.resume' {
            $ok = Invoke-Step -Id 'wu' -Label 'Resuming Windows Update' -Index 0 -Total 1 -Action { Resume-WindowsUpdates }
            Complete-Batch -Results @($ok) -What 'Windows Update'
        }
        'maintenance.schedule' {
            if (-not $RootDir.StartsWith($env:ProgramFiles, [StringComparison]::OrdinalIgnoreCase)) {
                throw 'Weekly maintenance can only be scheduled when NexoraKit is installed in Program Files.'
            }
            $ok = Invoke-Step -Id 'schedule' -Label 'Scheduling weekly maintenance' -Index 0 -Total 1 -Action { Register-WeeklyMaintenanceTask -InstallDir $RootDir }
            Complete-Batch -Results @($ok) -What 'Scheduling'
        }

        # ================= health / repair =================
        'health.fixall' {
            $ok = Invoke-Step -Id 'fixall' -Label 'Fixing safe issues (cleanup, Defender, firewall)' -Index 0 -Total 1 -Action { Invoke-FixAllSafeIssues -RootPath $RootDir }
            Complete-Batch -Results @($ok) -What 'Fix all'
        }
        'repair.run' {
            $map = [ordered]@{
                sfc     = @{ label = 'System file check (SFC)'; fn = { Invoke-SfcScan } }
                dism    = @{ label = 'Repair Windows image (DISM)'; fn = { Invoke-DismRestoreHealth } }
                wu      = @{ label = 'Reset Windows Update'; fn = { Invoke-WindowsUpdateReset } }
                network = @{ label = 'Reset network'; fn = { Invoke-NetworkReset } }
                store   = @{ label = 'Reset Microsoft Store'; fn = { Invoke-StoreReset } }
                spooler = @{ label = 'Fix print spooler'; fn = { Invoke-PrintSpoolerFix } }
                search  = @{ label = 'Rebuild search index'; fn = { Invoke-SearchIndexRebuild } }
            }
            $ids = Get-ArgIds 'ids' -Max 7
            $res = @(); $i = 0
            foreach ($id in $ids) {
                if (-not $map.Contains($id)) { throw "Unknown repair '$id'." }
                $res += Invoke-Step -Id $id -Label $map[$id].label -Index $i -Total $ids.Count -Action $map[$id].fn
                $i++
            }
            Complete-Batch -Results $res -What 'Repairs'
        }
        'restore.point' {
            $ok = Invoke-Step -Id 'restore' -Label 'Creating a System Restore point' -Index 0 -Total 1 -Action { New-NexoraRestorePoint -Description 'NexoraKit manual restore point' }
            Complete-Batch -Results @($ok) -What 'Restore point'
        }

        # ================= drivers / backup =================
        'drivers.backup' {
            $folder = Get-ArgPath 'folder'
            $ok = Invoke-Step -Id 'drivers' -Label 'Backing up drivers' -Index 0 -Total 1 -Action { Export-DriversBackup -DestinationFolder $folder }
            Complete-Batch -Results @($ok) -What 'Driver backup'
        }
        'drivers.scanUpdates' {
            $updates = @(Get-NexoraDriverUpdates)
            Send-Event -Type 'data' -Data ([PSCustomObject]@{ updates = $updates })
            Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message "Found $($updates.Count) available driver updates."
        }
        'drivers.installUpdates' {
            $ids = Get-ArgIds 'ids' -Max 100
            New-SafetyRestorePoint
            $ok = Invoke-Step -Id 'drivers' -Label "Installing $($ids.Count) driver update(s)" -Index 0 -Total 1 -Action { Install-NexoraDriverUpdates -Ids $ids }
            Complete-Batch -Results @($ok) -What 'Driver updates'
        }
        'drivers.rescan' {
            $ok = Invoke-Step -Id 'drivers' -Label 'Scanning for hardware changes' -Index 0 -Total 1 -Action { Invoke-NexoraDriverRescan }
            Complete-Batch -Results @($ok) -What 'Device rescan'
        }
        'drivers.restore' {
            $folder = Get-ArgPath 'folder' -MustExist -Folder
            $ok = Invoke-Step -Id 'drivers' -Label 'Restoring drivers' -Index 0 -Total 1 -Action { Import-DriversRestore -SourceFolder $folder }
            Complete-Batch -Results @($ok) -What 'Driver restore'
        }
        'drivers.optional' { Open-OptionalDriverUpdates | Out-Null; Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message 'Opened optional driver updates in Settings.' }
        'wifi.backup' {
            $file = Get-ArgPath 'file'
            $pw = Get-ArgPassword 'password'
            $ok = Invoke-Step -Id 'wifi' -Label 'Backing up Wi-Fi networks (encrypted)' -Index 0 -Total 1 -Action { Export-WifiProfilesEncrypted -OutputFile $file -Password $pw }
            Complete-Batch -Results @($ok) -What 'Wi-Fi backup'
        }
        'wifi.restore' {
            $file = Get-ArgPath 'file' -MustExist
            $pw = Get-ArgString 'password' -Required -MaxLength 256
            $ok = Invoke-Step -Id 'wifi' -Label 'Restoring Wi-Fi networks' -Index 0 -Total 1 -Action { Import-WifiProfilesEncrypted -BackupFile $file -Password $pw }
            Complete-Batch -Results @($ok) -What 'Wi-Fi restore'
        }
        'migration.create' {
            $dest = Get-ArgPath 'folder'
            $allowed = @('Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music')
            $folders = @(@(Get-Arg 'folders') | Where-Object { $allowed -contains $_ })
            if ($folders.Count -eq 0) { throw 'Choose at least one folder to back up.' }
            $wifiPw = Get-ArgString 'wifiPassword' -MaxLength 256
            if ($wifiPw -and $wifiPw.Length -lt 8) { throw 'The Wi-Fi password must be at least 8 characters.' }
            $params = @{ DestinationRoot = $dest; Folders = $folders; IncludeBookmarks = (Get-ArgBool 'bookmarks'); IncludeAppsList = (Get-ArgBool 'apps'); IncludeDrivers = (Get-ArgBool 'drivers'); IncludeWallpaper = (Get-ArgBool 'wallpaper') }
            if ($wifiPw) { $params.WifiPassword = $wifiPw }
            $ok = Invoke-Step -Id 'migration' -Label 'Creating migration pack (this can take a while)' -Index 0 -Total 1 -Action { New-MigrationPack @params }
            Complete-Batch -Results @($ok) -What 'Migration pack'
        }
        'migration.restore' {
            $src = Get-ArgPath 'folder' -MustExist -Folder
            $wifiPw = Get-ArgString 'wifiPassword' -MaxLength 256
            $params = @{ PackRoot = $src; RestoreApps = (Get-ArgBool 'apps'); RestoreDrivers = (Get-ArgBool 'drivers') }
            if ($wifiPw) { $params.WifiPassword = $wifiPw }
            $ok = Invoke-Step -Id 'migration' -Label 'Restoring migration pack' -Index 0 -Total 1 -Action { Restore-MigrationPack @params }
            Complete-Batch -Results @($ok) -What 'Migration restore'
        }

        # ================= USB maker =================
        'usb.create' {
            $iso = Get-ArgPath 'iso' -MustExist
            if ($iso -notmatch '\.iso$') { throw 'Choose a Windows .iso file.' }
            $disk = [int](Get-Arg 'disk')
            $confirm = [int](Get-Arg 'confirmDisk')
            if ($disk -ne $confirm) { throw 'The typed disk number does not match the selected USB drive.' }
            $ok = Invoke-Step -Id 'usb' -Label "Writing Windows installer to USB disk $disk (erases the drive)" -Index 0 -Total 1 -Action { New-WindowsInstallUsb -IsoPath $iso -DiskNumber $disk -ConfirmDiskNumber $confirm }
            Complete-Batch -Results @($ok) -What 'USB creation'
        }
        'usb.write' {
            # Raw byte-for-byte write (Linux / rescue images), verified with SHA-256 afterwards.
            $img = Get-ArgPath 'iso' -MustExist
            if ($img -notmatch '\.(iso|img)$') { throw 'Choose an .iso or .img file.' }
            $diskArg = Get-Arg 'disk'; $confirmArg = Get-Arg 'confirmDisk'
            if ($null -eq $diskArg -or $null -eq $confirmArg -or "$diskArg" -notmatch '^\d{1,3}$' -or "$confirmArg" -notmatch '^\d{1,3}$') { throw 'Choose a USB drive and type its disk number.' }
            $disk = [int]$diskArg; $confirm = [int]$confirmArg
            if ($disk -ne $confirm) { throw 'The typed disk number does not match the selected USB drive.' }
            Send-Event -Type 'progress' -Status 'Running' -Progress 1 -AppId 'usb' -Message "Preparing USB disk $disk (this erases the drive)..."
            $progress = { param($pct, $phase)
                # Writing is 0-80% of the bar, verifying 80-100%.
                $overall = if ($phase -eq 'write') { [int]($pct * 0.8) } else { 80 + [int]($pct * 0.2) }
                $label = if ($phase -eq 'write') { "Writing image: $pct%" } else { "Verifying: $pct%" }
                Send-Event -Type 'progress' -Status 'Running' -Progress $overall -AppId 'usb' -Message $label
            }
            $r = Write-RawImageToUsb -ImagePath $img -DiskNumber $disk -ConfirmDiskNumber $confirm -OnProgress $progress
            Send-Event -Type 'result' -Status $(if ($r.Success) { 'OK' } else { 'Failed' }) -Progress 100 -AppId 'usb' -Message $r.Message
            if (-not $r.Success) { exit 1 }
        }
        'isos.download' {
            $id = Get-ArgString 'id' -Required -Pattern '^[A-Za-z0-9._-]{1,80}$' -MaxLength 80
            $destination = Get-ArgPath 'path'
            $lastDownloadPct = -1
            $progress = { param($pct, $received, $total)
                if ($pct -eq $script:lastDownloadPct) { return }
                $script:lastDownloadPct = $pct
                $size = if ($total -gt 0) { '{0:N1} of {1:N1} GB' -f ($received / 1GB), ($total / 1GB) } else { '{0:N1} GB received' -f ($received / 1GB) }
                Send-Event -Type 'progress' -Status 'Running' -Progress $pct -AppId $id -Message "Downloading official image: $size"
            }
            $r = Save-OfficialIso -IsoId $id -OutputPath $destination -RootPath $RootDir -OnProgress $progress
            $payload = if ($r.Success) { [PSCustomObject]@{ path = $r.Path; sha256 = $r.Sha256 } } else { $null }
            Send-Event -Type 'result' -Status $(if ($r.Success) { 'OK' } else { 'Failed' }) -Progress 100 -AppId $id -Message $r.Message -Data $payload
            if (-not $r.Success) { exit 1 }
        }
        'usb.isoPage' { Open-MicrosoftIsoDownloadPage | Out-Null; Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message 'Opened the official Microsoft download page.' }

        # ================= licensing / reports =================
        'license.setKey' {
            $key = (Get-ArgString 'key' -Required -MaxLength 40).ToUpperInvariant()
            if (-not (Test-ProductKeyFormat -ProductKey $key)) { throw 'That is not a valid product key format (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX).' }
            $ok = Invoke-Step -Id 'license' -Label 'Installing your product key' -Index 0 -Total 1 -Action { Set-WindowsProductKey -ProductKey $key }
            Complete-Batch -Results @($ok) -What 'Product key'
        }
        'license.openActivation' { Open-ActivationSettings | Out-Null; Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message 'Opened Settings > Activation.' }
        'license.buy' { Open-MicrosoftPurchasePage | Out-Null; Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message 'Opened the official Microsoft store page.' }
        'report.system' {
            $tech = Get-ArgString 'technician' -MaxLength 80
            if (-not $tech) { $tech = 'NexoraOne Technician' }
            Send-Event -Type 'progress' -Status 'Running' -Progress 30 -Message 'Collecting hardware, disk and app information...'
            $r = Export-SystemReportHtml -TechnicianName $tech
            Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message "Report saved to $($r.Path)" -Data ([PSCustomObject]@{ path = $r.Path })
        }
        'system.inventoryExport' {
            $path = Get-ArgPath 'path'
            $r = Save-NexoraSystemInventory -Path $path
            Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message $r.Message
        }
        'report.battery' {
            $r = Export-BatteryReportHtml -OutputPath (Join-Path ([Environment]::GetFolderPath('Desktop')) ("NexoraKit-Battery-{0}.html" -f (Get-Date -Format 'yyyyMMdd-HHmmss')))
            $status = if ($r.Success) { 'OK' } else { 'Skipped' }
            Send-Event -Type 'result' -Status $status -Progress 100 -Message $(if ($r.Success) { "Battery report saved to $($r.Path)" } else { $r.Message }) -Data ([PSCustomObject]@{ path = $(if ($r.Success) { $r.Path } else { $null }) })
        }
        'report.support' {
            $r = New-SupportBundleZip
            Send-Event -Type 'result' -Status $(if ($r.Success) { 'OK' } else { 'Failed' }) -Progress 100 -Message $r.Message -Data ([PSCustomObject]@{ path = $r.Path })
        }
        'profile.export' {
            $folder = Get-ArgPath 'folder'
            $pw = Get-ArgString 'password' -MaxLength 256
            if ($pw -and $pw.Length -lt 8) { throw 'The password must be at least 8 characters.' }
            $settings = Get-Arg 'settings'
            Send-Event -Type 'progress' -Status 'Running' -Progress 20 -Message 'Exporting PC profile...'
            $r = Export-PCProfile -ProfileDir $folder -WifiPassword $pw -Settings $settings
            if (-not $r.Success) { Send-Event -Type 'result' -Status 'Failed' -Progress 100 -Message $r.Message; exit 1 }
            Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message $r.Message -Data ([PSCustomObject]@{ path = $r.ProfileDir; partCount = $r.PartCount })
        }
        'profile.import' {
            $folder = Get-ArgPath 'folder' -MustExist -Folder
            $parts = Get-ArgIds 'parts' -Max 20
            $pw = if ($parts -contains 'wifi') { Get-ArgPassword 'password' } else { Get-ArgString 'password' -MaxLength 256 }
            New-SafetyRestorePoint
            Send-Event -Type 'progress' -Status 'Running' -Progress 20 -Message 'Verifying SHA-256 hashes and importing profile...'
            $r = Import-PCProfile -ProfileDir $folder -Parts $parts -WifiPassword $pw -RootDir $RootDir
            if (-not $r.Success) { Send-Event -Type 'result' -Status 'Failed' -Progress 100 -Message $r.Message; exit 1 }
            Send-Event -Type 'result' -Status 'OK' -Progress 100 -Message $r.Message -Data ([PSCustomObject]@{ applied = $r.Applied; settings = $r.Settings })
        }

        # ================= printers =================
        'printers.list' {
            Send-Event -Type 'data' -Progress 100 -Data @(Get-PrinterInventory)
        }
        'printers.diagnostics' {
            $name = Get-ArgString 'name' -Required -MaxLength 200
            if (-not (Test-ValidPrinterName -PrinterName $name)) { throw "Printer not found: $name" }
            Send-Event -Type 'data' -Progress 100 -Data (Get-PrinterDiagnostics -PrinterName $name)
        }
        'printers.clearQueue' {
            $name = Get-ArgString 'name' -Required -MaxLength 200
            if (-not (Test-ValidPrinterName -PrinterName $name)) { throw "Printer not found: $name" }
            $ok = Invoke-Step -Id 'printer-clear' -Label "Clearing print queue for $name" -Index 0 -Total 1 -Action { Clear-PrinterQueue -PrinterName $name }
            Complete-Batch -Results @($ok) -What 'Clear print queue'
        }
        'printers.testPage' {
            $name = Get-ArgString 'name' -Required -MaxLength 200
            if (-not (Test-ValidPrinterName -PrinterName $name)) { throw "Printer not found: $name" }
            $ok = Invoke-Step -Id 'printer-test' -Label "Sending test page to $name" -Index 0 -Total 1 -Action { Send-PrinterTestPage -PrinterName $name }
            Complete-Batch -Results @($ok) -What 'Print test page'
        }
        'printers.setDefault' {
            $name = Get-ArgString 'name' -Required -MaxLength 200
            if (-not (Test-ValidPrinterName -PrinterName $name)) { throw "Printer not found: $name" }
            $ok = Invoke-Step -Id 'printer-default' -Label "Setting $name as default printer" -Index 0 -Total 1 -Action { Set-DefaultPrinterByName -PrinterName $name }
            Complete-Batch -Results @($ok) -What 'Set default printer'
        }
        'printers.maintenance' {
            $name = Get-ArgString 'name' -Required -MaxLength 200
            if (-not (Test-ValidPrinterName -PrinterName $name)) { throw "Printer not found: $name" }
            $ok = Invoke-Step -Id 'printer-maint' -Label "Opening maintenance for $name" -Index 0 -Total 1 -Action { Open-PrinterMaintenanceTab -PrinterName $name }
            Complete-Batch -Results @($ok) -What 'Printer maintenance'
        }
        default { throw "Unknown tool '$Tool'." }
    }
} catch {
    Send-Event -Type 'error' -Status 'Failed' -Progress 100 -Message $_.Exception.Message
    exit 1
}
