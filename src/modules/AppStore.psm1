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

function Update-NexoraApps {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string[]]$Ids, [Parameter(Mandatory = $true)][string]$RootPath)

    $catalog = Get-Content -LiteralPath (Join-Path $RootPath 'catalog\apps.json') -Raw | ConvertFrom-Json
    $known = @{}
    foreach ($app in $catalog) { if ($app.winget) { $known[[string]$app.id] = [string]$app.winget } }
    foreach ($id in $Ids) {
        if (-not $known.ContainsKey($id)) { throw "App '$id' is not in the approved catalog." }
    }
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'Windows Package Manager (winget) is not available.' }
    $results = @()
    foreach ($id in $Ids) {
        try {
            $r = Invoke-NativeTool winget.exe @('upgrade', '--id', $known[$id], '--exact', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
            if ($r.ExitCode -eq 0) {
                $results += [PSCustomObject]@{ Id = $id; Success = $true; Message = "Updated $id." }
            } else {
                $results += [PSCustomObject]@{ Id = $id; Success = $false; Message = "Could not update $id (winget exit code $($r.ExitCode))." }
            }
        } catch {
            $results += [PSCustomObject]@{ Id = $id; Success = $false; Message = "Could not update ${id}: $($_.Exception.Message)" }
        }
    }
    $failed = @($results | Where-Object { -not $_.Success }).Count
    return [PSCustomObject]@{ Success = ($failed -eq 0); Results = $results; Message = "Updated $($Ids.Count - $failed) of $($Ids.Count) app(s)." }
}

function Update-AllNexoraApps {
    [CmdletBinding()]
    param()
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'Windows Package Manager (winget) is not available.' }
    $r = Invoke-NativeTool winget.exe @('upgrade', '--all', '--include-unknown', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($r.ExitCode -ne 0) { throw "App updates failed (winget exit code $($r.ExitCode))." }
    return [PSCustomObject]@{ Success = $true; Message = 'All available winget app updates finished.' }
}

Export-ModuleMember -Function 'ConvertFrom-WingetTable', 'Get-NexoraInstalledApps', 'Get-NexoraAppUpdates', 'Update-NexoraApps', 'Update-AllNexoraApps'
