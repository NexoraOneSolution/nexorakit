<#
.SYNOPSIS
    NexoraKit Tweaks, Debloat, Privacy, Performance & Undo/State Module.
.DESCRIPTION
    Creates System Restore points before system modifications, saves previous
    registry/startup state to undo-state.json so every tweak can be undone,
    and manages Debloat, Privacy, Power Plans, and Startup Apps.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Protect-ProgramDataDirectory {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
    try {
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        $adminSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
        $sysSid   = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18')
        $usersSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')
        $inherit  = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
        $prop     = [System.Security.AccessControl.PropagationFlags]'None'
        $acl.SetOwner($adminSid)
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($adminSid, 'FullControl', $inherit, $prop, 'Allow')))
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sysSid, 'FullControl', $inherit, $prop, 'Allow')))
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($usersSid, 'ReadAndExecute', $inherit, $prop, 'Allow')))
        Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction SilentlyContinue
    } catch { Write-Verbose 'ACL update skipped in non-admin context' }
}

function Get-StateFilePath {
    [CmdletBinding()]
    param([string]$StatePath)

    if ($StatePath) { return $StatePath }

    $baseDir = Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit'
    $dir = Join-Path -Path $baseDir -ChildPath 'state'
    try {
        Protect-ProgramDataDirectory -Path $baseDir
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $test = Join-Path -Path $dir -ChildPath '.write'
        [IO.File]::WriteAllText($test, 'ok')
        Remove-Item -LiteralPath $test -Force -ErrorAction SilentlyContinue
        return (Join-Path -Path $dir -ChildPath 'undo-state.json')
    } catch {
        $fallback = Join-Path -Path $env:TEMP -ChildPath 'NexoraKit\state'
        if (-not (Test-Path -LiteralPath $fallback)) {
            New-Item -ItemType Directory -Path $fallback -Force | Out-Null
        }
        return (Join-Path -Path $fallback -ChildPath 'undo-state.json')
    }
}

function Get-TweaksCatalog {
    [CmdletBinding()]
    param([string]$RootPath)

    $base = if ($RootPath) { $RootPath } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
    $path = Join-Path -Path $base -ChildPath 'catalog\tweaks.json'
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Tweaks catalog not found: $path"
    }
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function New-NexoraRestorePoint {
    [CmdletBinding()]
    param(
        [string]$Description = 'NexoraKit Pre-Tweak Restore Point'
    )

    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        return [PSCustomObject]@{ Success = $true; Message = "System Restore point created: $Description" }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "Restore point skipped/unavailable: $($_.Exception.Message)" }
    }
}

function Read-UndoState {
    [CmdletBinding()]
    param([string]$StatePath)

    $file = Get-StateFilePath -StatePath $StatePath
    if (-not (Test-Path -LiteralPath $file)) {
        return @{}
    }
    try {
        $raw = Get-Content -LiteralPath $file -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }
        $obj = $raw | ConvertFrom-Json
        $ht = @{}
        foreach ($prop in $obj.PSObject.Properties) {
            $ht[$prop.Name] = $prop.Value
        }
        return $ht
    } catch {
        return @{}
    }
}

function Save-UndoState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$State,
        [string]$StatePath
    )

    $file = Get-StateFilePath -StatePath $StatePath
    $parent = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $file -Encoding UTF8
}

function Invoke-ApplyTweak {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Tweak,
        [string]$StatePath,
        [switch]$SkipRestorePoint
    )

    if (-not $SkipRestorePoint) {
        [void](New-NexoraRestorePoint -Description "NexoraKit: $($Tweak.name)")
    }

    $state = Read-UndoState -StatePath $StatePath
    $backupChanges = New-Object System.Collections.ArrayList

    foreach ($c in $Tweak.changes) {
        $existed = $false
        $prevVal = $null
        $prevType = $c.type

        if (Test-Path -LiteralPath $c.path) {
            $item = Get-ItemProperty -LiteralPath $c.path -Name $c.name -ErrorAction SilentlyContinue
            if ($null -ne $item) {
                $existed = $true
                $prevVal = $item.($c.name)
            }
        } else {
            New-Item -Path $c.path -Force | Out-Null
        }

        [void]$backupChanges.Add([PSCustomObject]@{
            path     = $c.path
            name     = $c.name
            type     = $prevType
            existed  = $existed
            oldValue = $prevVal
        })

        Set-ItemProperty -LiteralPath $c.path -Name $c.name -Value $c.value -Type $c.type -Force
    }

    if (-not $state.ContainsKey($Tweak.id)) {
        $state[$Tweak.id] = [PSCustomObject]@{
            id        = $Tweak.id
            name      = $Tweak.name
            appliedAt = (Get-Date).ToString('o')
            changes   = @($backupChanges)
        }
        Save-UndoState -State $state -StatePath $StatePath
    }

    return [PSCustomObject]@{ Success = $true; Id = $Tweak.id; Name = $Tweak.name; Message = 'Applied (undo state saved)' }
}

function Invoke-UndoTweak {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TweakId,
        [string]$StatePath,
        # Extra "path|name" keys that may be reverted (used by tests and by callers with their own catalogs)
        [string[]]$AdditionalAllowedKeys = @()
    )

    $state = Read-UndoState -StatePath $StatePath
    if (-not $state.ContainsKey($TweakId)) {
        return [PSCustomObject]@{ Success = $false; Id = $TweakId; Message = 'No saved undo state found for this tweak.' }
    }

    $cat = Get-TweaksCatalog
    $allowedRegistry = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($grp in @($cat.debloatTweaks, $cat.privacyTweaks, $cat.performanceTweaks)) {
        foreach ($tw in $grp) {
            foreach ($tc in $tw.changes) { [void]$allowedRegistry.Add("$($tc.path)|$($tc.name)") }
        }
    }
    if (Get-Command -Name 'Get-ExplorerTweaksCatalog' -ErrorAction SilentlyContinue) {
        foreach ($tw in @(Get-ExplorerTweaksCatalog)) {
            foreach ($tc in $tw.changes) { [void]$allowedRegistry.Add("$($tc.path)|$($tc.name)") }
        }
    }
    foreach ($k in $AdditionalAllowedKeys) { [void]$allowedRegistry.Add($k) }

    $entry = $state[$TweakId]
    foreach ($c in $entry.changes) {
        $isAllowed = $allowedRegistry.Contains("$($c.path)|$($c.name)") -or ($TweakId -like 'startup-*' -and $c.path -match '^HK(CU|LM):\\Software\\Microsoft\\Windows\\CurrentVersion\\Run$')
        if (-not $isAllowed) {
            return [PSCustomObject]@{ Success = $false; Id = $TweakId; Message = "Blocked undo for untrusted registry path '$($c.path)'." }
        }
        if ($c.existed) {
            if (-not (Test-Path -LiteralPath $c.path)) {
                New-Item -Path $c.path -Force | Out-Null
            }
            Set-ItemProperty -LiteralPath $c.path -Name $c.name -Value $c.oldValue -Type $c.type -Force
        } else {
            if (Test-Path -LiteralPath $c.path) {
                Remove-ItemProperty -LiteralPath $c.path -Name $c.name -ErrorAction SilentlyContinue
            }
        }
    }

    $state.Remove($TweakId)
    Save-UndoState -State $state -StatePath $StatePath
    return [PSCustomObject]@{ Success = $true; Id = $TweakId; Message = 'Reverted to previous state' }
}

function Invoke-UndoAllTweaks {
    [CmdletBinding()]
    param([string]$StatePath)

    $state = Read-UndoState -StatePath $StatePath
    $ids = @($state.Keys)
    $results = New-Object System.Collections.ArrayList
    foreach ($id in $ids) {
        [void]$results.Add((Invoke-UndoTweak -TweakId $id -StatePath $StatePath))
    }
    return @($results)
}

function Get-InstalledBloatware {
    [CmdletBinding()]
    param([string]$RootPath)

    $cat = Get-TweaksCatalog -RootPath $RootPath
    $installed = @()
    try {
        $installed = Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique
    } catch {
        $installed = @()
    }

    $list = New-Object System.Collections.ArrayList
    foreach ($app in $cat.bloatwareApps) {
        $isPresent = ($installed -contains $app.id)
        [void]$list.Add([PSCustomObject]@{
            Id        = $app.id
            Name      = $app.name
            Protected = [bool]$app.protected
            Installed = $isPresent
        })
    }
    return @($list)
}

function Remove-SelectedBloatware {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$PackageNames
    )

    $results = New-Object System.Collections.ArrayList
    foreach ($pkgName in $PackageNames) {
        try {
            $pkgs = Get-AppxPackage -Name $pkgName -AllUsers -ErrorAction SilentlyContinue
            foreach ($p in $pkgs) {
                Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop
            }
            $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $pkgName }
            foreach ($pr in $prov) {
                Remove-AppxProvisionedPackage -Online -PackageName $pr.PackageName -ErrorAction SilentlyContinue | Out-Null
            }
            [void]$results.Add([PSCustomObject]@{ Id = $pkgName; Status = 'Removed'; Message = 'Appx removed (reinstallable from Store)' })
        } catch {
            [void]$results.Add([PSCustomObject]@{ Id = $pkgName; Status = 'Failed'; Message = $_.Exception.Message })
        }
    }
    return @($results)
}

function Remove-OneDriveClient {
    [CmdletBinding()]
    param()

    try {
        Stop-Process -Name 'OneDrive' -Force -ErrorAction SilentlyContinue
        $setup64 = Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe'
        $setup32 = Join-Path $env:SystemRoot 'System32\OneDriveSetup.exe'
        $exe = if (Test-Path -LiteralPath $setup64) { $setup64 } elseif (Test-Path -LiteralPath $setup32) { $setup32 } else { $null }
        if (-not $exe) {
            return [PSCustomObject]@{ Success = $false; Message = 'OneDriveSetup.exe not found on this system.' }
        }
        Start-Process -FilePath $exe -ArgumentList '/uninstall' -Wait -NoNewWindow
        return [PSCustomObject]@{ Success = $true; Message = 'OneDrive uninstalled. Reinstall anytime from onedrive.live.com.' }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = $_.Exception.Message }
    }
}

function Set-PowerPlanMode {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Saver', 'Balanced', 'High', 'Ultimate')]
        [string]$Plan
    )

    # Windows aliases: SCHEME_MAX is Power Saver; SCHEME_MIN is High Performance.
    $alias = @{ 'Saver' = 'SCHEME_MAX'; 'Balanced' = 'SCHEME_BALANCED'; 'High' = 'SCHEME_MIN' }
    $target = $alias[$Plan]

    if ($Plan -eq 'Ultimate') {
        $template = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
        $target = Get-UltimatePlanGuid
        if (-not $target) {
            # Hidden on most PCs: copy the template; Windows gives the copy a new GUID.
            $dup = Invoke-NativeTool powercfg.exe @('-duplicatescheme', $template)
            $m = [regex]::Match(($dup.Output -join "`n"), '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
            if (-not $m.Success) { return [PSCustomObject]@{ Success = $false; Plan = $Plan; Message = 'Ultimate Performance is not available on this edition of Windows.' } }
            $target = $m.Value
        }
    }

    $r = Invoke-NativeTool powercfg.exe @('/setactive', $target)
    $ok = ($r.ExitCode -eq 0)
    $label = @{ Saver = 'Power saver'; Balanced = 'Balanced'; High = 'High performance'; Ultimate = 'Ultimate performance' }[$Plan]
    return [PSCustomObject]@{ Success = $ok; Plan = $Plan; Message = $(if ($ok) { "Power mode set to $label" } else { "Could not switch power mode: $($r.Errors -join ' ')" }) }
}

function Get-UltimatePlanGuid {
    # Returns the GUID of an existing Ultimate Performance plan (template or copy), or $null.
    $list = (Invoke-NativeTool powercfg.exe @('/list')).Output
    foreach ($line in $list) {
        if ($line -match 'e9a42b02-d5df-448d-aa00-03f14749eb61' -or $line -match '\(Ultimate') {
            $m = [regex]::Match($line, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
            if ($m.Success) { return $m.Value }
        }
    }
    return $null
}

function Get-PowerPlanMode {
    # Returns Saver | Balanced | High | Ultimate | Custom for the active plan.
    [CmdletBinding()]
    param()
    $guidRx = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    $active = [regex]::Match(((Invoke-NativeTool powercfg.exe @('/getactivescheme')).Output -join ' '), $guidRx).Value
    if (-not $active) { return 'Custom' }
    foreach ($kv in @{ 'Saver' = 'SCHEME_MAX'; 'Balanced' = 'SCHEME_BALANCED'; 'High' = 'SCHEME_MIN' }.GetEnumerator()) {
        $g = [regex]::Match(((Invoke-NativeTool powercfg.exe @('/query', $kv.Value)).Output | Select-Object -First 1), $guidRx).Value
        if ($g -and $g -ieq $active) { return $kv.Key }
    }
    if ((Get-UltimatePlanGuid) -ieq $active) { return 'Ultimate' }
    return 'Custom'
}

function Get-StartupAppsList {
    [CmdletBinding()]
    param()

    $items = New-Object System.Collections.ArrayList
    $runKeys = @(
        @{ Scope = 'User'; Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' },
        @{ Scope = 'Machine'; Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' }
    )
    foreach ($rk in $runKeys) {
        if (Test-Path -LiteralPath $rk.Path) {
            $props = (Get-Item -LiteralPath $rk.Path).Property
            foreach ($p in $props) {
                $val = (Get-ItemProperty -LiteralPath $rk.Path -Name $p).$p
                [void]$items.Add([PSCustomObject]@{
                    Name    = $p
                    Scope   = $rk.Scope
                    Path    = $rk.Path
                    Command = $val
                    Enabled = $true
                })
            }
        }
    }
    return @($items)
}

function Disable-StartupApp {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string]$RegistryPath,
        [string]$StatePath
    )

    if (-not (Test-Path -LiteralPath $RegistryPath)) {
        return [PSCustomObject]@{ Success = $false; Message = 'Registry path not found' }
    }
    $item = Get-ItemProperty -LiteralPath $RegistryPath -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $item) {
        return [PSCustomObject]@{ Success = $false; Message = "Startup entry '$Name' not found" }
    }

    $state = Read-UndoState -StatePath $StatePath
    $keyId = "startup-$Name"
    $state[$keyId] = [PSCustomObject]@{
        id        = $keyId
        name      = "Startup App: $Name"
        appliedAt = (Get-Date).ToString('o')
        changes   = @([PSCustomObject]@{
            path     = $RegistryPath
            name     = $Name
            type     = 'String'
            existed  = $true
            oldValue = $item.$Name
        })
    }
    Save-UndoState -State $state -StatePath $StatePath
    Remove-ItemProperty -LiteralPath $RegistryPath -Name $Name -Force
    return [PSCustomObject]@{ Success = $true; Message = "Disabled startup app '$Name' (undo state saved)" }
}

Export-ModuleMember -Function @(
    'Get-StateFilePath',
    'Get-TweaksCatalog',
    'New-NexoraRestorePoint',
    'Read-UndoState',
    'Save-UndoState',
    'Invoke-ApplyTweak',
    'Invoke-UndoTweak',
    'Invoke-UndoAllTweaks',
    'Get-InstalledBloatware',
    'Remove-SelectedBloatware',
    'Remove-OneDriveClient',
    'Set-PowerPlanMode',
    'Get-PowerPlanMode',
    'Get-UltimatePlanGuid',
    'Get-StartupAppsList',
    'Disable-StartupApp'
)
