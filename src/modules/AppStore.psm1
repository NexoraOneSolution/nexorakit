Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function ConvertFrom-WingetTable {
    [CmdletBinding()]
    param([string[]]$Lines)

    $rows = @()
    $columns = $null
    foreach ($line in $Lines) {
        if ($null -eq $columns) {
            if ($line -match '^\s*Name\s+Id\s+Version(?:\s+Available)?(?:\s+Source)?\s*$') {
                $columns = [ordered]@{}
                foreach ($column in @('Name', 'Id', 'Version', 'Available', 'Source')) {
                    $match = [regex]::Match($line, "(?<!\S)$column(?=\s|$)")
                    if ($match.Success) { $columns[$column] = $match.Index }
                }
            }
            continue
        }
        if ($line -match '^\s*-{3,}') { continue }
        if ($line -match '^\s*$' -or $line -match '^\s*\d+\s+upgrades? available') { continue }

        $versionStart = [int]$columns['Version']
        if ($versionStart -gt 0 -and ($line.Length -lt $versionStart -or -not [char]::IsWhiteSpace($line[$versionStart - 1]))) {
            if ($line -match '^\s*(.*?)\s{2,}([A-Za-z0-9][A-Za-z0-9._+-]*)\s{2,}(\S+)(?:\s{2,}(\S+))?(?:\s{2,}(\S+))?\s*$') {
                $rows += [PSCustomObject]@{ Name = $matches[1].Trim(); Id = $matches[2]; Version = $matches[3]; Available = $matches[4]; Source = $matches[5] }
            }
            continue
        }

        $fieldNames = @('Name', 'Id', 'Version', 'Available', 'Source' | Where-Object { $columns.Contains($_) })
        $values = @{}
        for ($i = 0; $i -lt $fieldNames.Count; $i++) {
            $field = $fieldNames[$i]
            $start = [int]$columns[$field]
            $end = $line.Length
            if ($i -lt ($fieldNames.Count - 1)) { $end = [int]$columns[$fieldNames[$i + 1]] }
            if ($start -ge $line.Length) { $values[$field] = ''; continue }
            $end = [Math]::Min($end, $line.Length)
            if ($end -gt $start) { $values[$field] = $line.Substring($start, $end - $start).Trim() }
            else { $values[$field] = '' }
        }

        if ($values.Id -match '^[A-Za-z0-9][A-Za-z0-9._+-]*$' -and $values.Name -and $values.Version) {
            $rows += [PSCustomObject]@{
                Name = $values.Name; Id = $values.Id; Version = $values.Version
                Available = $values.Available; Source = $values.Source
            }
        }
    }
    return $rows
}

function Get-NexoraInstalledApps {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$RootPath)

    $catalogPath = Join-Path $RootPath 'catalog\apps.json'
    $catalog = Get-Content -LiteralPath $catalogPath -Raw | ConvertFrom-Json
    $byWinget = @{}
    foreach ($app in $catalog) { if ($app.winget) { $byWinget[[string]$app.winget] = $app } }
    $found = @{}

    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        $result = Invoke-NativeTool winget.exe @('list', '--accept-source-agreements', '--disable-interactivity', '--output-locale', 'en-US')
        foreach ($row in (ConvertFrom-WingetTable -Lines $result.Output)) {
            $app = $byWinget[$row.Id]
            $found[$row.Id.ToLowerInvariant()] = [PSCustomObject]@{
                name = $row.Name; version = $row.Version; source = if ($row.Source) { $row.Source } else { 'winget' }
                wingetId = $row.Id; catalogId = if ($app) { $app.id } else { $null }
            }
        }
    }

    $uninstallPaths = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($path in $uninstallPaths) {
        foreach ($entry in (Get-ItemProperty -Path $path -ErrorAction SilentlyContinue)) {
            if (-not $entry.DisplayName -or $entry.SystemComponent -eq 1 -or $entry.ParentKeyName) { continue }
            $key = ([string]$entry.DisplayName).ToLowerInvariant()
            $alreadyListed = @($found.Values | Where-Object { ([string]$_.name).Equals([string]$entry.DisplayName, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
            if (-not $found.ContainsKey($key) -and -not $alreadyListed) {
                $found[$key] = [PSCustomObject]@{ name = [string]$entry.DisplayName; version = [string]$entry.DisplayVersion; source = 'Windows'; wingetId = $null; catalogId = $null }
            }
        }
    }
    return @($found.Values | Sort-Object name)
}

function Get-NexoraAppUpdates {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$RootPath)

    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { return @() }
    $catalog = Get-Content -LiteralPath (Join-Path $RootPath 'catalog\apps.json') -Raw | ConvertFrom-Json
    $byWinget = @{}
    foreach ($app in $catalog) { if ($app.winget) { $byWinget[[string]$app.winget] = $app } }
    $result = Invoke-NativeTool winget.exe @('upgrade', '--include-unknown', '--accept-source-agreements', '--disable-interactivity', '--output-locale', 'en-US')
    $rows = ConvertFrom-WingetTable -Lines $result.Output
    return @($rows | ForEach-Object {
        $app = $byWinget[$_.Id]
        [PSCustomObject]@{ name = $_.Name; version = $_.Version; availableVersion = $_.Available; source = if ($_.Source) { $_.Source } else { 'winget' }; wingetId = $_.Id; catalogId = if ($app) { $app.id } else { $null } }
    })
}

# winget exit codes that are not a failure for "update this app": nothing newer applies.
$script:WingetNoUpdateCodes = @(-1978335189)   # 0x8A15002B UPDATE_NOT_APPLICABLE

function Get-WingetUpgradeMessage {
    [CmdletBinding()]
    param([string]$Name, [int]$ExitCode)
    switch ($ExitCode) {
        0 { return "Updated $Name." }
        { $script:WingetNoUpdateCodes -contains $_ } { return "$Name is already up to date." }
        -1978334975 { return "$Name is open. Close it and try again." }   # 0x8A150101 INSTALL_PACKAGE_IN_USE
        default { return "Could not update $Name (winget exit code $ExitCode). If the app is open, close it and try again." }
    }
}

function Invoke-WingetUpgradeOne {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$WingetId, [string]$Name = $WingetId, [string]$ResultId = $WingetId)
    try {
        $r = Invoke-NativeTool winget.exe @('upgrade', '--id', $WingetId, '--exact', '--include-unknown', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        $ok = ($r.ExitCode -eq 0) -or ($script:WingetNoUpdateCodes -contains $r.ExitCode)
        return [PSCustomObject]@{ Id = $ResultId; Name = $Name; Success = $ok; Message = (Get-WingetUpgradeMessage -Name $Name -ExitCode $r.ExitCode) }
    } catch {
        return [PSCustomObject]@{ Id = $ResultId; Name = $Name; Success = $false; Message = "Could not update ${Name}: $($_.Exception.Message)" }
    }
}

function Update-NexoraApps {
    <#
    .SYNOPSIS
        Updates apps one by one. -Ids are catalog ids; -WingetIds are ids that winget itself lists as
        having an update right now (checked again here, so nothing else can be passed through).
    #>
    [CmdletBinding()]
    param([string[]]$Ids = @(), [string[]]$WingetIds = @(), [Parameter(Mandatory = $true)][string]$RootPath)

    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'Windows Package Manager (winget) is not available.' }
    $targets = @()
    if ($Ids.Count) {
        $catalog = Get-Content -LiteralPath (Join-Path $RootPath 'catalog\apps.json') -Raw | ConvertFrom-Json
        $known = @{}
        foreach ($app in $catalog) { if ($app.winget) { $known[[string]$app.id] = $app } }
        foreach ($id in $Ids) {
            if (-not $known.ContainsKey($id)) { throw "App '$id' is not in the approved catalog." }
            $targets += [PSCustomObject]@{ WingetId = [string]$known[$id].winget; Name = [string]$known[$id].name; ResultId = $id }
        }
    }
    if ($WingetIds.Count) {
        $available = @{}
        foreach ($u in @(Get-NexoraAppUpdates -RootPath $RootPath)) { $available[[string]$u.wingetId] = $u }
        foreach ($wid in $WingetIds) {
            if (-not $available.ContainsKey($wid)) { throw "'$wid' has no update listed by winget right now. Refresh the list and try again." }
            $targets += [PSCustomObject]@{ WingetId = $wid; Name = [string]$available[$wid].name; ResultId = $wid }
        }
    }
    if ($targets.Count -eq 0) { throw 'Choose at least one app to update.' }
    $results = @(foreach ($t in $targets) { Invoke-WingetUpgradeOne -WingetId $t.WingetId -Name $t.Name -ResultId $t.ResultId })
    $failed = @($results | Where-Object { -not $_.Success }).Count
    return [PSCustomObject]@{ Success = ($failed -eq 0); Results = $results; Message = "Updated $($targets.Count - $failed) of $($targets.Count) app(s)." }
}

function Update-AllNexoraApps {
    <#
    .SYNOPSIS
        Updates every app winget lists, one at a time, so one app that is open or fails does not
        stop or hide the others. Returns one result per app.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$RootPath, [scriptblock]$OnProgress)
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'Windows Package Manager (winget) is not available.' }
    $updates = @(Get-NexoraAppUpdates -RootPath $RootPath)
    $results = @()
    $i = 0
    foreach ($u in $updates) {
        if ($OnProgress) { & $OnProgress $i $updates.Count ([string]$u.name) }
        $results += Invoke-WingetUpgradeOne -WingetId ([string]$u.wingetId) -Name ([string]$u.name)
        $i++
    }
    $failed = @($results | Where-Object { -not $_.Success }).Count
    $msg = if ($updates.Count -eq 0) { 'All apps are already up to date.' } else { "Updated $($updates.Count - $failed) of $($updates.Count) app(s)." }
    return [PSCustomObject]@{ Success = ($failed -eq 0); Results = $results; Message = $msg }
}

Export-ModuleMember -Function 'ConvertFrom-WingetTable', 'Get-NexoraInstalledApps', 'Get-NexoraAppUpdates', 'Update-NexoraApps', 'Update-AllNexoraApps', 'Get-WingetUpgradeMessage'
