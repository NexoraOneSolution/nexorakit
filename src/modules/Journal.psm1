<#
.SYNOPSIS
    NexoraKit Undo Timeline & Action Journal Module.
.DESCRIPTION
    Records every change (tweak, debloat, cleanup, install) in
    %ProgramData%\NexoraKit\journal.json and supports rolling back a single
    action or all reversible tweaks applied since a chosen date.
#>

function Get-JournalFilePath {
    [CmdletBinding()]
    param([string]$CustomPath)

    if ($CustomPath) { return $CustomPath }
    $dir = Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit'
    if (-not (Test-Path -LiteralPath $dir)) {
        try { New-Item -ItemType Directory -Path $dir -Force | Out-Null } catch { }
    }
    return (Join-Path -Path $dir -ChildPath 'journal.json')
}

function Get-JournalEntryList {
    [CmdletBinding()]
    param([string]$JournalPath)

    $file = Get-JournalFilePath -CustomPath $JournalPath
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        return @()
    }
    try {
        $raw = Get-Content -LiteralPath $file -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
        return @($raw | ConvertFrom-Json)
    } catch {
        return @()
    }
}

function Add-JournalEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Category,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$Description,
        [bool]$Reversible = $false,
        [string]$JournalPath
    )

    $file = Get-JournalFilePath -CustomPath $JournalPath
    $entries = New-Object System.Collections.ArrayList
    foreach ($e in (Get-JournalEntryList -JournalPath $file)) {
        [void]$entries.Add($e)
    }

    $newEntry = [PSCustomObject]@{
        id          = [guid]::NewGuid().ToString('N').Substring(0, 8)
        timestamp   = (Get-Date).ToString('o')
        category    = $Category
        actionId    = $ActionId
        description = $Description
        reversible  = $Reversible
    }
    [void]$entries.Add($newEntry)

    $parent = Split-Path -Parent $file
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    @($entries) | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file -Encoding UTF8
    return $newEntry
}

function Invoke-JournalRollbackSince {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][DateTime]$SinceDate,
        [string]$JournalPath,
        [string]$StatePath
    )

    $tweaksMod = Join-Path -Path $PSScriptRoot -ChildPath 'Tweaks.psm1'
    Import-Module $tweaksMod -Force

    $entries = Get-JournalEntryList -JournalPath $JournalPath
    $targets = @($entries | Where-Object {
        $_.reversible -eq $true -and ([DateTime]::Parse($_.timestamp) -ge $SinceDate)
    })

    $reverted = New-Object System.Collections.ArrayList
    foreach ($t in $targets) {
        $res = Invoke-UndoTweak -TweakId $t.actionId -StatePath $StatePath
        [void]$reverted.Add($res)
    }

    return [PSCustomObject]@{
        Success       = $true
        RevertedCount = @($reverted | Where-Object { $_.Success }).Count
        Results       = @($reverted)
    }
}

Export-ModuleMember -Function @(
    'Get-JournalFilePath',
    'Get-JournalEntryList',
    'Add-JournalEntry',
    'Invoke-JournalRollbackSince'
)
