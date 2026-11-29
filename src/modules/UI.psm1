<#
.SYNOPSIS
    NexoraKit Console UI Module.
.DESCRIPTION
    Provides branded ASCII banner, colored status output, system summary display,
    and numbered menu helpers for the NexoraKit console TUI.
#>

function Show-NexoraBanner {
    [CmdletBinding()]
    param(
        [switch]$NoClear
    )

    if (-not $NoClear) {
        try {
            Clear-Host
        } catch {
            # Ignore when running in non-interactive hosts
        }
    }

    $logo = @(
        ' _   _                             _  ___ _   '
        '| \ | | _____  _____  _ __ __ _   | |/ (_) |_ '
        '|  \| |/ _ \ \/ / _ \| ''__/ _` |  | '' /| | __|'
        '| |\  |  __/>  < (_) | | | (_| |  | . \| | |_ '
        '|_| \_|\___/_/\_\___/|_|  \__,_|  |_|\_\_|\__|'
    )

    Write-Host ''
    foreach ($line in $logo) {
        Write-Host "  $line" -ForegroundColor Cyan
    }
    Write-Host ''
    Write-Host '  NexoraKit — Free All-in-One PC Setup Toolkit by NexoraOne Solution' -ForegroundColor White
    Write-Host '  One command. Every app. Clean PC.' -ForegroundColor DarkGray
    Write-Host '  Web: https://nexorakit.nexoraonesolution.com  |  Support: nexorakit-support@nexoraonesolution.com' -ForegroundColor DarkGray
    Write-Host ('  ' + ('-' * 76)) -ForegroundColor DarkCyan
    Write-Host ''
}

function Write-Status {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [ValidateSet('Info', 'OK', 'Warn', 'Error', 'Skip')]
        [string]$Level = 'Info'
    )

    $prefix = switch ($Level) {
        'Info'  { '[INFO]'; break }
        'OK'    { '[ OK ]'; break }
        'Warn'  { '[WARN]'; break }
        'Error' { '[ERR ]'; break }
        'Skip'  { '[SKIP]'; break }
    }

    $color = switch ($Level) {
        'Info'  { 'Cyan'; break }
        'OK'    { 'Green'; break }
        'Warn'  { 'Yellow'; break }
        'Error' { 'Red'; break }
        'Skip'  { 'DarkGray'; break }
    }

    Write-Host "  $prefix " -ForegroundColor $color -NoNewline
    Write-Host $Message
}

function Show-SystemSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Summary
    )

    Write-Host '  System Summary' -ForegroundColor Yellow
    Write-Host ('  ' + ('-' * 40)) -ForegroundColor DarkGray

    $wingetText = if ($Summary.WingetPresent) { "Yes ($($Summary.WingetVersion))" } else { 'Missing (auto-install available)' }
    $wingetColor = if ($Summary.WingetPresent) { 'Green' } else { 'Yellow' }

    $netText  = if ($Summary.OfflineMode) { 'Offline Pack Detected (Local Mode)' } elseif ($Summary.IsOnline) { 'Online' } else { 'Offline' }
    $netColor = if ($Summary.OfflineMode) { 'Cyan' } elseif ($Summary.IsOnline) { 'Green' } else { 'Yellow' }

    $adminText  = if ($Summary.IsAdmin) { 'Administrator' } else { 'Standard User (some tweaks disabled)' }
    $adminColor = if ($Summary.IsAdmin) { 'Green' } else { 'Yellow' }

    Write-Host ('  {0,-16}: ' -f 'OS')           -NoNewline -ForegroundColor Gray; Write-Host "$($Summary.OSName) (Build $($Summary.Build))" -ForegroundColor White
    Write-Host ('  {0,-16}: ' -f 'Architecture') -NoNewline -ForegroundColor Gray; Write-Host $Summary.Architecture -ForegroundColor White
    Write-Host ('  {0,-16}: ' -f 'Free Disk')    -NoNewline -ForegroundColor Gray; Write-Host "$($Summary.FreeDiskGB) GB" -ForegroundColor White
    Write-Host ('  {0,-16}: ' -f 'winget')       -NoNewline -ForegroundColor Gray; Write-Host $wingetText -ForegroundColor $wingetColor
    Write-Host ('  {0,-16}: ' -f 'Connectivity') -NoNewline -ForegroundColor Gray; Write-Host $netText -ForegroundColor $netColor
    Write-Host ('  {0,-16}: ' -f 'Privileges')   -NoNewline -ForegroundColor Gray; Write-Host $adminText -ForegroundColor $adminColor
    Write-Host ''
}

function Show-SectionHeader {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title
    )

    Write-Host ''
    Write-Host "  $Title" -ForegroundColor Yellow
    Write-Host ('  ' + ('-' * $Title.Length)) -ForegroundColor DarkGray
}

function Read-MenuChoice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,

        [string[]]$ValidChoices,

        [string]$DefaultChoice
    )

    while ($true) {
        $suffix = if ($DefaultChoice) { " [$DefaultChoice]" } else { '' }
        Write-Host "  $Prompt$suffix`: " -NoNewline -ForegroundColor Cyan
        $inputVal = Read-Host
        if ([string]::IsNullOrWhiteSpace($inputVal) -and $DefaultChoice) {
            $inputVal = $DefaultChoice
        }
        $trimmed = $inputVal.Trim()

        if (-not $ValidChoices -or $ValidChoices.Count -eq 0) {
            return $trimmed
        }

        foreach ($valid in $ValidChoices) {
            if ($trimmed -ieq $valid) {
                return $valid
            }
        }

        Write-Status "Invalid choice '$trimmed'. Valid options: $($ValidChoices -join ', ')" -Level Warn
    }
}

function Wait-KeyPress {
    [CmdletBinding()]
    param(
        [string]$Message = 'Press Enter to continue...'
    )

    Write-Host ''
    Write-Host "  $Message" -ForegroundColor DarkGray -NoNewline
    [void](Read-Host)
}

Export-ModuleMember -Function @(
    'Show-NexoraBanner',
    'Write-Status',
    'Show-SystemSummary',
    'Show-SectionHeader',
    'Read-MenuChoice',
    'Wait-KeyPress'
)
