<#
.SYNOPSIS
    NexoraKit Main Entry Point.
.DESCRIPTION
    Orchestrates system detection, OS selection, software catalog & install engine,
    PC maintenance tools, self-installation, and the WPF Dark/Light GUI.
#>
[CmdletBinding()]
param(
    [string]$Preset,
    [string]$Apps,
    [string]$Tweaks,
    [string]$Code,
    [string]$Action,
    [switch]$Silent,
    [switch]$Json,
    [switch]$GUI,
    [switch]$Install,
    [string]$OS,
    [switch]$NoTranscript
)

function Write-JsonEvent {
    param(
        [string]$Type,
        [string]$Step,
        [string]$AppId = '',
        [string]$Status = 'OK',
        [int]$Progress = 0,
        [string]$Message = ''
    )
    $ev = [PSCustomObject]@{
        type     = $Type
        step     = $Step
        appId    = $AppId
        status   = $Status
        progress = $Progress
        message  = $Message
    }
    Write-Output ($ev | ConvertTo-Json -Compress)
}

$ErrorActionPreference = 'Stop'

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir    = Split-Path -Parent $ScriptDir
$ModulesDir = Join-Path -Path $ScriptDir -ChildPath 'modules'

Import-Module (Join-Path -Path $ModulesDir -ChildPath 'SecureData.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'ReleaseTrust.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Detect.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'UI.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Install.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Tweaks.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Cleanup.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Repair.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Drivers.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Licensing.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Report.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'SelfInstall.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'WifiBackup.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'Backup.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'UsbMaker.psm1') -Force
Import-Module (Join-Path -Path $ModulesDir -ChildPath 'CloudAgent.psm1') -Force

# Setup transcript logging (Portable USB mode keeps logs on the USB drive)
$transcriptStarted = $false
if (-not $NoTranscript) {
    $isPortable = Test-PortableUsbMode -RootPath $RootDir
    try {
        # Harden %ProgramData%\NexoraKit (owner/ACL reset, no junctions) BEFORE writing anything there.
        $logDir = if ($isPortable) { Join-Path -Path $RootDir -ChildPath 'logs' } else { Initialize-NexoraDataDirectory -SubPath 'logs' }
        if (-not (Test-Path -LiteralPath $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $testFile = Join-Path -Path $logDir -ChildPath '.write-test'
        [IO.File]::WriteAllText($testFile, 'ok')
        Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Warning "Using a temporary log folder: $($_.Exception.Message)"
        $logDir = Join-Path -Path $env:TEMP -ChildPath 'NexoraKit\logs'
        if (-not (Test-Path -LiteralPath $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
    }

    $logFile = Join-Path -Path $logDir -ChildPath ("NexoraKit-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    try {
        Start-Transcript -Path $logFile -Append | Out-Null
        $transcriptStarted = $true
    } catch { }
}

function Select-TargetOS {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$DetectedSummary,
        [string]$PresetOS
    )

    if ($PresetOS) { return Resolve-SelectedOS -Choice $PresetOS -DetectedSummary $DetectedSummary }

    $options = Get-SupportedOSOptions
    Show-SectionHeader -Title 'Step 1: Select Operating System'
    foreach ($opt in $options) {
        $tag = if ($opt.Key -eq 'A') { " -> $($DetectedSummary.OSName) ($($DetectedSummary.Architecture))" } else { '' }
        Write-Host ("  [{0}] {1}{2}" -f $opt.Key, $opt.Name, $tag) -ForegroundColor White
    }
    Write-Host ''

    $validKeys = @($options | ForEach-Object { $_.Key })
    $choice = Read-MenuChoice -Prompt 'Select OS' -ValidChoices $validKeys -DefaultChoice 'A'
    return Resolve-SelectedOS -Choice $choice -DetectedSummary $DetectedSummary
}

function Invoke-InteractiveQueueWithRetry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][PSCustomObject[]]$AppsToInstall)

    $onProgress = {
        param($idx, $total, $app, $status, $res)
        if ($status -eq 'Installing') {
            Write-Host ("  [{0}/{1}] Installing {2}..." -f $idx, $total, $app.name) -ForegroundColor Cyan
        } else {
            $lvl = switch ($status) { 'OK' { 'OK'; break } 'Skipped' { 'Skip'; break } default { 'Error' } }
            Write-Status ("{0} -> {1} ({2})" -f $app.name, $res.Status, $res.Message) -Level $lvl
        }
    }

    $results = Invoke-AppInstallQueue -Apps $AppsToInstall -OnProgress $onProgress
    Show-InstallResultsTable -Results $results

    $failedIds = @($results | Where-Object { $_.Status -eq 'Failed' } | ForEach-Object { $_.Id })
    if ($failedIds.Count -gt 0) {
        Write-Host ''
        $retry = Read-MenuChoice -Prompt 'Retry failed apps? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'N'
        if ($retry -ieq 'Y') {
            $retryApps = @($AppsToInstall | Where-Object { $failedIds -contains $_.id })
            $retryResults = Invoke-AppInstallQueue -Apps $retryApps -Force -OnProgress $onProgress
            Show-InstallResultsTable -Results $retryResults
        }
    }
}

function Show-CustomAppSelector {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][PSCustomObject]$TargetOS)

    $allApps    = Get-AppCatalog -RootPath $RootDir -OSFamily $TargetOS.Family
    $categories = Get-CatalogCategories -RootPath $RootDir -OSFamily $TargetOS.Family
    $selected   = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $currentCat = 'All'
    $searchTerm = ''

    while ($true) {
        Show-NexoraBanner
        $filtered = @($allApps)
        if ($currentCat -ne 'All') { $filtered = @($filtered | Where-Object { $_.category -eq $currentCat }) }
        if ($searchTerm) {
            $q = $searchTerm.Trim()
            $filtered = @($filtered | Where-Object { $_.name -like "*$q*" -or $_.id -like "*$q*" -or $_.description -like "*$q*" })
        }

        Show-SectionHeader -Title ("Custom App Selection | Filter: {0}{1} | Selected: {2}" -f $currentCat, $(if ($searchTerm) { " / '$searchTerm'" } else { '' }), $selected.Count)
        for ($i = 0; $i -lt $filtered.Count; $i++) {
            $a = $filtered[$i]
            $mark = if ($selected.Contains($a.id)) { '[x]' } else { '[ ]' }
            $color = if ($selected.Contains($a.id)) { 'Green' } else { 'White' }
            Write-Host ("  {0,3}. {1} {2,-28} ({3})" -f ($i + 1), $mark, $a.name, $a.category) -ForegroundColor $color
        }

        Write-Host ''
        Write-Host '  Commands: [number] toggle  |  [A] Select all shown  |  [C] Filter category  |  [S] Search' -ForegroundColor DarkCyan
        Write-Host '            [V] Save preset  |  [I] Install selected  |  [B] Back' -ForegroundColor DarkCyan
        Write-Host ''

        $cmd = Read-MenuChoice -Prompt 'Action'
        if ($cmd -match '^\d+$') {
            $idx = [int]$cmd - 1
            if ($idx -ge 0 -and $idx -lt $filtered.Count) {
                $id = $filtered[$idx].id
                if ($selected.Contains($id)) { [void]$selected.Remove($id) } else { [void]$selected.Add($id) }
            }
            continue
        }

        switch ($cmd.ToUpperInvariant()) {
            'A' { foreach ($a in $filtered) { [void]$selected.Add($a.id) } }
            'C' {
                Show-SectionHeader -Title 'Filter by Category'
                Write-Host '  [0] All' -ForegroundColor White
                for ($c = 0; $c -lt $categories.Count; $c++) { Write-Host ("  [{0}] {1}" -f ($c + 1), $categories[$c]) -ForegroundColor White }
                $cChoice = Read-MenuChoice -Prompt 'Category number'
                if ($cChoice -eq '0') { $currentCat = 'All' }
                elseif ($cChoice -match '^\d+$') {
                    $cIdx = [int]$cChoice - 1
                    if ($cIdx -ge 0 -and $cIdx -lt $categories.Count) { $currentCat = $categories[$cIdx] }
                }
            }
            'S' { $searchTerm = Read-MenuChoice -Prompt 'Search text (blank to clear)' }
            'V' {
                if ($selected.Count -gt 0) {
                    $pName = Read-MenuChoice -Prompt 'Preset name'
                    $pPath = Read-MenuChoice -Prompt 'Save path' -DefaultChoice (Join-Path $env:ProgramData "NexoraKit\presets\$pName.json")
                    $saved = Export-CustomPreset -Path $pPath -Name $pName -AppIds @($selected)
                    Write-Status "Saved custom preset to $saved" -Level OK
                } else { Write-Status 'Select at least one app first.' -Level Warn }
                Wait-KeyPress
            }
            'I' {
                if ($selected.Count -gt 0) {
                    $toInstall = @($allApps | Where-Object { $selected.Contains($_.id) })
                    Invoke-InteractiveQueueWithRetry -AppsToInstall $toInstall
                } else { Write-Status 'No apps selected.' -Level Warn }
                Wait-KeyPress
            }
            'B' { return }
        }
    }
}

function Show-InstallSoftwareMenu {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][PSCustomObject]$TargetOS)

    while ($true) {
        Show-NexoraBanner
        Show-SectionHeader -Title "Install Software ($($TargetOS.Name))"
        $presets = Get-BuiltInPresets -RootPath $RootDir
        for ($i = 0; $i -lt $presets.Count; $i++) {
            $p = $presets[$i]
            Write-Host ("  [{0}] {1,-16} - {2} ({3} apps)" -f ($i + 1), $p.name, $p.description, $p.apps.Count) -ForegroundColor White
        }
        Write-Host '  [C] Custom Selection (Browse categories, search, save preset)' -ForegroundColor Cyan
        Write-Host '  [L] Load Custom Preset JSON' -ForegroundColor Cyan
        Write-Host '  [B] Back to Main Menu' -ForegroundColor DarkGray
        Write-Host ''

        $choice = Read-MenuChoice -Prompt 'Select preset or option'
        if ($choice -ieq 'B') { return }
        if ($choice -ieq 'C') { Show-CustomAppSelector -TargetOS $TargetOS; continue }
        if ($choice -ieq 'L') {
            $jsonPath = Read-MenuChoice -Prompt 'Path to preset JSON'
            try {
                $apps = Import-CustomPreset -Path $jsonPath -RootPath $RootDir -OSFamily $TargetOS.Family
                Invoke-InteractiveQueueWithRetry -AppsToInstall $apps
            } catch { Write-Status $_.Exception.Message -Level Error }
            Wait-KeyPress; continue
        }

        if ($choice -match '^\d+$') {
            $idx = [int]$choice - 1
            if ($idx -ge 0 -and $idx -lt $presets.Count) {
                $chosen = $presets[$idx]
                $apps = Get-PresetApps -PresetName $chosen.id -RootPath $RootDir -OSFamily $TargetOS.Family
                Write-Status "Starting preset '$($chosen.name)' ($($apps.Count) apps)..." -Level Info
                Invoke-InteractiveQueueWithRetry -AppsToInstall $apps
                Wait-KeyPress
            }
        }
    }
}

function Show-TweakGroupMenu {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][PSCustomObject[]]$TweaksList
    )

    while ($true) {
        Show-NexoraBanner
        Show-SectionHeader -Title $Title
        $state = Read-UndoState
        for ($i = 0; $i -lt $TweaksList.Count; $i++) {
            $t = $TweaksList[$i]
            $appliedTag = if ($state.ContainsKey($t.id)) { ' [APPLIED]' } else { '' }
            $color = if ($appliedTag) { 'Green' } else { 'White' }
            Write-Host ("  [{0}] {1}{2}" -f ($i + 1), $t.name, $appliedTag) -ForegroundColor $color
            Write-Host ("      {0}" -f $t.description) -ForegroundColor DarkGray
        }
        Write-Host '  [A] Apply All  |  [U] Undo by Number  |  [B] Back' -ForegroundColor Cyan
        Write-Host ''

        $choice = Read-MenuChoice -Prompt 'Select tweak number or action'
        if ($choice -ieq 'B') { return }
        if ($choice -ieq 'A') {
            $confirm = Read-MenuChoice -Prompt 'Create restore point and apply all tweaks in this group? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'N'
            if ($confirm -ieq 'Y') {
                $rp = New-NexoraRestorePoint -Description "NexoraKit: $Title"
                Write-Status $rp.Message -Level $(if ($rp.Success) { 'OK' } else { 'Warn' })
                foreach ($t in $TweaksList) {
                    $res = Invoke-ApplyTweak -Tweak $t -SkipRestorePoint
                    Write-Status "$($res.Name): $($res.Message)" -Level OK
                }
                Wait-KeyPress
            }
            continue
        }
        if ($choice -ieq 'U') {
            $uNum = Read-MenuChoice -Prompt 'Enter tweak number to undo'
            if ($uNum -match '^\d+$') {
                $idx = [int]$uNum - 1
                if ($idx -ge 0 -and $idx -lt $TweaksList.Count) {
                    $res = Invoke-UndoTweak -TweakId $TweaksList[$idx].id
                    Write-Status $res.Message -Level $(if ($res.Success) { 'OK' } else { 'Warn' })
                    Wait-KeyPress
                }
            }
            continue
        }
        if ($choice -match '^\d+$') {
            $idx = [int]$choice - 1
            if ($idx -ge 0 -and $idx -lt $TweaksList.Count) {
                $res = Invoke-ApplyTweak -Tweak $TweaksList[$idx]
                Write-Status "$($res.Name): $($res.Message)" -Level OK
                Wait-KeyPress
            }
        }
    }
}

function Show-PCToolsMenu {
    [CmdletBinding()]
    param()

    $tCat = Get-TweaksCatalog -RootPath $RootDir

    while ($true) {
        Show-NexoraBanner
        Show-SectionHeader -Title 'PC Tools (Reversible & Restore-Point Protected)'
        Write-Host '  [1] Debloat (Appx Bloatware, Start Ads, Copilot/Recall, OneDrive)' -ForegroundColor White
        Write-Host '  [2] Privacy (Telemetry, Advertising ID, Activity, Camera/Mic)' -ForegroundColor White
        Write-Host '  [3] Cleanup (Temp, WU Cache, Browser Caches, DISM Cleanup)' -ForegroundColor White
        Write-Host '  [4] Repair (SFC, DISM, WU Reset, Network Reset, Store, Spooler)' -ForegroundColor White
        Write-Host '  [5] Performance (Power Plans, Visual Effects, Game Mode, Startup)' -ForegroundColor White
        Write-Host '  [6] Windows & Office Licensing (Official Status & Key Entry)' -ForegroundColor White
        Write-Host '  [U] Undo All Applied Tweaks' -ForegroundColor Yellow
        Write-Host '  [B] Back to Main Menu' -ForegroundColor DarkGray
        Write-Host ''

        $c = Read-MenuChoice -Prompt 'Choose PC tool' -ValidChoices @('1', '2', '3', '4', '5', '6', 'U', 'B')
        switch ($c.ToUpperInvariant()) {
            '1' {
                Show-NexoraBanner
                Show-SectionHeader -Title 'Debloat Options'
                Write-Host '  [1] Debloat Registry Tweaks (Ads, Copilot/Recall, Bing Search)' -ForegroundColor White
                Write-Host '  [2] Remove Preinstalled Appx Bloatware' -ForegroundColor White
                Write-Host '  [3] Uninstall OneDrive (warn: sync files first!)' -ForegroundColor Yellow
                Write-Host '  [B] Back' -ForegroundColor DarkGray
                $dc = Read-MenuChoice -Prompt 'Select' -ValidChoices @('1', '2', '3', 'B')
                if ($dc -eq '1') { Show-TweakGroupMenu -Title 'Debloat Registry Tweaks' -TweaksList $tCat.debloatTweaks }
                elseif ($dc -eq '2') {
                    $bloat = @(Get-InstalledBloatware -RootPath $RootDir | Where-Object { $_.Installed })
                    if ($bloat.Count -eq 0) { Write-Status 'No listed bloatware apps are installed.' -Level OK; Wait-KeyPress }
                    else {
                        for ($i = 0; $i -lt $bloat.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $bloat[$i].Name) -ForegroundColor $(if ($bloat[$i].Protected) { 'DarkGray' } else { 'White' }) }
                        $nums = Read-MenuChoice -Prompt 'Enter numbers to remove (comma-separated, or ALL-UNPROTECTED)'
                        $targets = @()
                        if ($nums -ieq 'ALL-UNPROTECTED') { $targets = @($bloat | Where-Object { -not $_.Protected } | ForEach-Object { $_.Id }) }
                        else {
                            foreach ($n in ($nums -split ',')) {
                                if ($n.Trim() -match '^\d+$') {
                                    $idx = [int]$n.Trim() - 1
                                    if ($idx -ge 0 -and $idx -lt $bloat.Count) { $targets += $bloat[$idx].Id }
                                }
                            }
                        }
                        if ($targets.Count -gt 0) {
                            $conf = Read-MenuChoice -Prompt "Remove $($targets.Count) Appx package(s)? (Y/N)" -ValidChoices @('Y', 'N') -DefaultChoice 'N'
                            if ($conf -ieq 'Y') {
                                foreach ($r in (Remove-SelectedBloatware -PackageNames $targets)) { Write-Status "$($r.Id): $($r.Status)" -Level Info }
                            }
                        }
                        Wait-KeyPress
                    }
                } elseif ($dc -eq '3') {
                    $conf = Read-MenuChoice -Prompt 'Ensure OneDrive files are synced! Uninstall OneDrive? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'N'
                    if ($conf -ieq 'Y') { $r = Remove-OneDriveClient; Write-Status $r.Message -Level $(if ($r.Success) { 'OK' } else { 'Error' }); Wait-KeyPress }
                }
            }
            '2' { Show-TweakGroupMenu -Title 'Privacy Tweaks' -TweaksList $tCat.privacyTweaks }
            '3' {
                Show-NexoraBanner
                Show-SectionHeader -Title 'System Cleanup'
                $incBrowsers = (Read-MenuChoice -Prompt 'Clean closed browser caches (Chrome/Edge/Firefox)? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'Y') -ieq 'Y'
                $incRecycle  = (Read-MenuChoice -Prompt 'Empty Recycle Bin? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'N') -ieq 'Y'
                $incDism     = (Read-MenuChoice -Prompt 'Run DISM Component Cleanup (slow)? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'N') -ieq 'Y'
                $res = Invoke-SystemCleanup -IncludeBrowsers:$incBrowsers -IncludeRecycleBin:$incRecycle -IncludeDISM:$incDism
                $totalMB = 0
                foreach ($item in $res) {
                    $totalMB += $item.FreedMB
                    Write-Status ("{0,-24} | {1,8} MB | {2} ({3})" -f $item.Item, $item.FreedMB, $item.Status, $item.Message) -Level $(if ($item.Status -eq 'OK') { 'OK' } else { 'Skip' })
                }
                Write-Status ("Total space freed: {0} MB" -f [math]::Round($totalMB, 2)) -Level OK
                Wait-KeyPress
            }
            '4' {
                Show-NexoraBanner
                Show-SectionHeader -Title 'System Repair'
                Write-Host '  [1] SFC /scannow  |  [2] DISM /RestoreHealth  |  [3] Windows Update Reset' -ForegroundColor White
                Write-Host '  [4] Network Reset |  [5] Store Reset          |  [6] Print Spooler Fix  |  [7] Search Rebuild' -ForegroundColor White
                Write-Host '  [B] Back' -ForegroundColor DarkGray
                $rc = Read-MenuChoice -Prompt 'Select repair task' -ValidChoices @('1', '2', '3', '4', '5', '6', '7', 'B')
                $rRes = switch ($rc) {
                    '1' { Invoke-SfcScan } '2' { Invoke-DismRestoreHealth } '3' { Invoke-WindowsUpdateReset }
                    '4' { Invoke-NetworkReset } '5' { Invoke-StoreReset } '6' { Invoke-PrintSpoolerFix } '7' { Invoke-SearchIndexRebuild } default { $null }
                }
                if ($rRes) {
                    Write-Status "$($rRes.Task): $($rRes.Message)" -Level $(if ($rRes.Success) { 'OK' } else { 'Error' })
                    if ($rRes.RebootRecommended) { Write-Status 'A system reboot is recommended.' -Level Warn }
                    Wait-KeyPress
                }
            }
            '5' {
                Show-NexoraBanner
                Show-SectionHeader -Title 'Performance & Startup'
                Write-Host '  [1] Performance Registry Tweaks  |  [2] Set Power Plan  |  [3] Manage Startup Apps  |  [B] Back' -ForegroundColor White
                $pc = Read-MenuChoice -Prompt 'Select' -ValidChoices @('1', '2', '3', 'B')
                if ($pc -eq '1') { Show-TweakGroupMenu -Title 'Performance Tweaks' -TweaksList $tCat.performanceTweaks }
                elseif ($pc -eq '2') {
                    $plan = Read-MenuChoice -Prompt 'Plan (Balanced / High / Ultimate)' -ValidChoices @('Balanced', 'High', 'Ultimate')
                    $pr = Set-PowerPlanMode -Plan $plan
                    Write-Status $pr.Message -Level $(if ($pr.Success) { 'OK' } else { 'Error' })
                    Wait-KeyPress
                } elseif ($pc -eq '3') {
                    $sApps = Get-StartupAppsList
                    for ($i = 0; $i -lt $sApps.Count; $i++) { Write-Host ("  [{0}] {1} ({2})" -f ($i + 1), $sApps[$i].Name, $sApps[$i].Scope) -ForegroundColor White }
                    $sNum = Read-MenuChoice -Prompt 'Enter number to disable (or blank)'
                    if ($sNum -match '^\d+$') {
                        $idx = [int]$sNum - 1
                        if ($idx -ge 0 -and $idx -lt $sApps.Count) {
                            $dr = Disable-StartupApp -Name $sApps[$idx].Name -RegistryPath $sApps[$idx].Path
                            Write-Status $dr.Message -Level $(if ($dr.Success) { 'OK' } else { 'Error' })
                        }
                    }
                    Wait-KeyPress
                }
            }
            '6' {
                Show-NexoraBanner
                Show-SectionHeader -Title 'Official Windows & Office Licensing'
                $wLic = Get-WindowsLicenseStatus
                $oLic = Get-OfficeLicenseStatus
                Write-Status "Windows: $($wLic.Product) -> $($wLic.Status)" -Level Info
                Write-Status "Office : $($oLic.Details)" -Level Info
                Write-Host ''
                Write-Host '  [1] Enter Product Key  |  [2] Activation Settings  |  [3] Microsoft Purchase Page  |  [B] Back' -ForegroundColor White
                $lc = Read-MenuChoice -Prompt 'Select' -ValidChoices @('1', '2', '3', 'B')
                if ($lc -eq '1') {
                    $key = Read-MenuChoice -Prompt 'Enter 25-character key (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX)'
                    $kr = Set-WindowsProductKey -ProductKey $key
                    Write-Status $kr.Message -Level $(if ($kr.Success) { 'OK' } else { 'Error' })
                    Wait-KeyPress
                } elseif ($lc -eq '2') { Open-ActivationSettings }
                elseif ($lc -eq '3') { Open-MicrosoftPurchasePage }
            }
            'U' {
                $conf = Read-MenuChoice -Prompt 'Revert all applied NexoraKit tweaks? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'N'
                if ($conf -ieq 'Y') {
                    foreach ($u in (Invoke-UndoAllTweaks)) { Write-Status "$($u.Id): $($u.Message)" -Level Info }
                    Wait-KeyPress
                }
            }
            'B' { return }
        }
    }
}

function Show-ReportAndDriversMenu {
    [CmdletBinding()]
    param()

    while ($true) {
        Show-NexoraBanner
        Show-SectionHeader -Title 'System Report & Driver Backup'
        Write-Host '  [1] Generate Branded HTML System Report' -ForegroundColor White
        Write-Host '  [2] Generate Battery Health Report' -ForegroundColor White
        Write-Host '  [3] Back Up All Third-Party Drivers (pnputil)' -ForegroundColor White
        Write-Host '  [4] Restore Drivers from Backup Folder' -ForegroundColor White
        Write-Host '  [5] Open Windows Update Optional Driver Updates' -ForegroundColor White
        Write-Host '  [B] Back to Main Menu' -ForegroundColor DarkGray
        Write-Host ''

        $c = Read-MenuChoice -Prompt 'Choose option' -ValidChoices @('1', '2', '3', '4', '5', 'B')
        switch ($c.ToUpperInvariant()) {
            '1' {
                $tech = Read-MenuChoice -Prompt 'Technician name' -DefaultChoice 'NexoraOne Technician'
                $out = Export-SystemReportHtml -TechnicianName $tech
                Write-Status "Report saved to: $($out.Path)" -Level OK
                $open = Read-MenuChoice -Prompt 'Open report in browser? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'Y'
                if ($open -ieq 'Y') { Start-Process $out.Path }
                Wait-KeyPress
            }
            '2' {
                $br = Export-BatteryReportHtml
                Write-Status "Battery report: $($br.Path) (Success: $($br.Success))" -Level $(if ($br.Success) { 'OK' } else { 'Warn' })
                Wait-KeyPress
            }
            '3' {
                $dest = Read-MenuChoice -Prompt 'Backup folder (blank for default on system drive)'
                $dr = Export-DriversBackup -DestinationFolder $dest
                Write-Status $dr.Message -Level $(if ($dr.Success) { 'OK' } else { 'Error' })
                Wait-KeyPress
            }
            '4' {
                $src = Read-MenuChoice -Prompt 'Driver backup folder path'
                $rr = Import-DriversRestore -SourceFolder $src
                Write-Status $rr.Message -Level $(if ($rr.Success) { 'OK' } else { 'Error' })
                Wait-KeyPress
            }
            '5' { Open-OptionalDriverUpdates }
            'B' { return }
        }
    }
}

function Show-MainMenu {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Summary,
        [Parameter(Mandatory = $true)][PSCustomObject]$TargetOS
    )

    while ($true) {
        Show-NexoraBanner
        Show-SystemSummary -Summary $Summary
        Write-Status ("Target OS: {0} ({1})" -f $TargetOS.Name, $TargetOS.Architecture) -Level Info

        if (-not $TargetOS.IsLocalMatch) {
            Write-Status "Note: '$($TargetOS.Name)' differs from local OS. On Linux/macOS run: curl -fsSL https://nexorakit.nexoraonesolution.com | sh" -Level Warn
        }

        Show-SectionHeader -Title 'Main Menu'
        Write-Host '  [1] Install Software (Presets & App Catalog)' -ForegroundColor White
        Write-Host '  [2] Update All Installed Apps' -ForegroundColor White
        Write-Host '  [3] PC Tools (Debloat, Privacy, Cleanup, Repair, Licensing)' -ForegroundColor White
        Write-Host '  [4] System Report & Driver Backup' -ForegroundColor White
        Write-Host '  [5] Launch WPF GUI (Dark/Light Theme)' -ForegroundColor Cyan
        Write-Host '  [6] Re-run System Detection & OS Selection' -ForegroundColor White
        Write-Host '  [7] Install NexoraKit on this PC' -ForegroundColor Cyan
        Write-Host '  [8] Extra Tools (Wi-Fi Backup, File Migration, USB Maker)' -ForegroundColor White
        Write-Host '  [Q] Quit' -ForegroundColor DarkGray
        Write-Host ''

        $choice = Read-MenuChoice -Prompt 'Choose an option' -ValidChoices @('1', '2', '3', '4', '5', '6', '7', '8', 'Q')

        switch ($choice.ToUpperInvariant()) {
            '1' { Show-InstallSoftwareMenu -TargetOS $TargetOS }
            '2' {
                Show-SectionHeader -Title 'Update All Installed Apps'
                $res = Invoke-UpdateAllApps
                Write-Status $res.Message -Level $(if ($res.Success) { 'OK' } else { 'Warn' })
                Wait-KeyPress
            }
            '3' { Show-PCToolsMenu }
            '4' { Show-ReportAndDriversMenu }
            '5' {
                . (Join-Path -Path $ScriptDir -ChildPath 'gui\GuiApp.ps1')
                Start-NexoraKitGui -RootDir $RootDir
            }
            '6' {
                $Summary  = Get-SystemSummary -RootPath $RootDir
                $TargetOS = Select-TargetOS -DetectedSummary $Summary
            }
            '7' {
                $conf = Read-MenuChoice -Prompt "Install the NexoraKit command line to %ProgramFiles%\NexoraKit CLI with shortcuts and the 'nexorakit' PATH command? (Y/N)" -ValidChoices @('Y', 'N') -DefaultChoice 'Y'
                if ($conf -ieq 'Y') {
                    $desk = (Read-MenuChoice -Prompt 'Create Desktop shortcut too? (Y/N)' -ValidChoices @('Y', 'N') -DefaultChoice 'Y') -ieq 'Y'
                    $ir = Install-NexoraKitOnPC -SourceRoot $RootDir -CreateDesktopShortcut:$desk
                    Write-Status $ir.Message -Level $(if ($ir.Success) { 'OK' } else { 'Error' })
                    Wait-KeyPress
                }
            }
            '8' {
                Show-NexoraBanner
                Show-SectionHeader -Title 'Extra Tools'
                Write-Host '  [1] Encrypted Wi-Fi Backup / Restore' -ForegroundColor White
                Write-Host '  [2] Create Migration Pack (Files, Bookmarks, Apps, Drivers)' -ForegroundColor White
                Write-Host '  [3] Restore Migration Pack' -ForegroundColor White
                Write-Host '  [4] Windows Install USB Maker (Removable USB Only)' -ForegroundColor White
                Write-Host '  [B] Back' -ForegroundColor DarkGray
                $ec = Read-MenuChoice -Prompt 'Select' -ValidChoices @('1', '2', '3', '4', 'B')
                if ($ec -eq '1') {
                    $act = Read-MenuChoice -Prompt 'Export or Restore? (E/R)' -ValidChoices @('E', 'R')
                    $pw  = Read-MenuChoice -Prompt 'Encryption password (min 6 chars)'
                    if ($act -ieq 'E') {
                        $out = Read-MenuChoice -Prompt 'Output .nxkwifi path' -DefaultChoice (Join-Path ([Environment]::GetFolderPath('Desktop')) 'wifi-backup.nxkwifi')
                        $r = Export-WifiProfilesEncrypted -OutputFile $out -Password $pw
                        Write-Status $r.Message -Level $(if ($r.Success) { 'OK' } else { 'Error' })
                    } else {
                        $inF = Read-MenuChoice -Prompt 'Path to .nxkwifi file'
                        $r = Import-WifiProfilesEncrypted -BackupFile $inF -Password $pw
                        Write-Status $r.Message -Level $(if ($r.Success) { 'OK' } else { 'Error' })
                    }
                    Wait-KeyPress
                } elseif ($ec -eq '2') {
                    $dest = Read-MenuChoice -Prompt 'Migration pack destination folder'
                    $r = New-MigrationPack -DestinationRoot $dest -IncludeBookmarks -IncludeAppsList -IncludeWallpaper
                    Write-Status $r.Message -Level $(if ($r.Success) { 'OK' } else { 'Error' })
                    Wait-KeyPress
                } elseif ($ec -eq '3') {
                    $src = Read-MenuChoice -Prompt 'Migration pack folder path'
                    $r = Restore-MigrationPack -PackRoot $src -RestoreApps
                    Write-Status $r.Message -Level $(if ($r.Success) { 'OK' } else { 'Error' })
                    Wait-KeyPress
                } elseif ($ec -eq '4') {
                    $disks = Get-RemovableUsbDisks
                    if ($disks.Count -eq 0) { Write-Status 'No removable USB drives detected.' -Level Warn }
                    else {
                        foreach ($d in $disks) { Write-Host "  Disk $($d.Number): $($d.FriendlyName) ($($d.SizeGB) GB)" -ForegroundColor White }
                        $iso = Read-MenuChoice -Prompt 'Path to Windows 10/11 .iso'
                        $dn  = [int](Read-MenuChoice -Prompt 'Target USB Disk Number')
                        $cn  = [int](Read-MenuChoice -Prompt "Type Disk Number ($dn) again to confirm wipe")
                        $r = New-WindowsInstallUsb -IsoPath $iso -DiskNumber $dn -ConfirmDiskNumber $cn
                        Write-Status $r.Message -Level $(if ($r.Success) { 'OK' } else { 'Error' })
                    }
                    Wait-KeyPress
                }
            }
            'Q' {
                Write-Status 'Thank you for using NexoraKit by NexoraOne Solution.' -Level OK
                return
            }
        }
    }
}

try {
    $summary = Get-SystemSummary -RootPath $RootDir

    if ($Json) {
        $targetOS = Resolve-SelectedOS -Choice ($(if ($OS) { $OS } else { 'A' })) -DetectedSummary $summary
        Write-JsonEvent -Type 'detect' -Step 'detect' -Status 'OK' -Progress 10 -Message "$($summary.OSName) ($($summary.Architecture)) | winget=$($summary.WingetPresent)"

        if ($Action -eq 'detect') { return }
        if ($Action -eq 'update-all') {
            Write-JsonEvent -Type 'progress' -Step 'update-all' -Status 'Running' -Progress 30 -Message 'Updating all installed apps...'
            $ur = Invoke-UpdateAllApps
            Write-JsonEvent -Type 'result' -Step 'update-all' -Status $(if ($ur.Success) { 'OK' } else { 'Warn' }) -Progress 100 -Message $ur.Message
            return
        }
        if ($Action -eq 'cleanup') {
            Write-JsonEvent -Type 'progress' -Step 'cleanup' -Status 'Running' -Progress 30 -Message 'Running system cleanup...'
            $cr = Invoke-SystemCleanup -IncludeBrowsers
            $tot = [math]::Round((($cr | Measure-Object -Property FreedMB -Sum).Sum), 2)
            Write-JsonEvent -Type 'result' -Step 'cleanup' -Status 'OK' -Progress 100 -Message "Cleanup complete. Freed $tot MB."
            return
        }
        if ($Action -eq 'report') {
            $rr = Export-SystemReportHtml -TechnicianName 'NexoraOne Technician'
            Write-JsonEvent -Type 'result' -Step 'report' -Status 'OK' -Progress 100 -Message "Report exported to $($rr.Path)"
            return
        }

        $queue = New-Object System.Collections.ArrayList
        if ($Code) {
            $cleanCode = $Code.Trim().ToUpperInvariant()
            if ($cleanCode -notmatch '^NXK-') { $cleanCode = "NXK-$cleanCode" }
            try {
                $shared = Invoke-RestMethod -Uri "https://nexorakit-forms.nexoraonesolution.com/api/presets/$cleanCode" -TimeoutSec 10
                if ($shared.apps) {
                    $catalog = Get-AppCatalog -RootPath $RootDir -OSFamily $targetOS.Family
                    foreach ($id in $shared.apps) {
                        $m = $catalog | Where-Object { $_.id -ieq $id } | Select-Object -First 1
                        if ($m) { [void]$queue.Add($m) }
                    }
                }
            } catch {
                Write-Status "Could not load share code '$cleanCode': $($_.Exception.Message)" -Level Warn
            }
        }
        if ($Preset) {
            foreach ($a in (Get-PresetApps -PresetName $Preset -RootPath $RootDir -OSFamily $targetOS.Family)) { [void]$queue.Add($a) }
        }
        if ($Apps) {
            $catalog = Get-AppCatalog -RootPath $RootDir -OSFamily $targetOS.Family
            foreach ($id in ($Apps -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                $m = $catalog | Where-Object { $_.id -ieq $id } | Select-Object -First 1
                if ($m) { [void]$queue.Add($m) }
            }
        }
        if ($queue.Count -gt 0) {
            [void](Invoke-AppInstallQueue -Apps @($queue) -OnProgress {
                param($idx, $total, $app, $status, $res)
                $pct = [int][math]::Round(($idx / [math]::Max(1, $total)) * 100)
                $msg = if ($res) { $res.Message } else { "Installing $($app.name)..." }
                Write-JsonEvent -Type $(if ($res) { 'result' } else { 'progress' }) -Step 'install' -AppId $app.id -Status $status -Progress $pct -Message $msg
            })
        }
        return
    }

    if ($Install) {
        Show-NexoraBanner -NoClear
        $ir = Install-NexoraKitOnPC -SourceRoot $RootDir -CreateDesktopShortcut
        Write-Status $ir.Message -Level $(if ($ir.Success) { 'OK' } else { 'Error' })
        if ($Silent) { return }
    }

    if ($Silent) {
        Show-NexoraBanner -NoClear
        Show-SystemSummary -Summary $summary
        $targetOS = Resolve-SelectedOS -Choice ($(if ($OS) { $OS } else { 'A' })) -DetectedSummary $summary
        Write-Status "Silent mode: $($targetOS.Name) ($($targetOS.Architecture))." -Level Info

        $queue = New-Object System.Collections.ArrayList
        if ($Code) {
            $cleanCode = $Code.Trim().ToUpperInvariant()
            if ($cleanCode -notmatch '^NXK-') { $cleanCode = "NXK-$cleanCode" }
            try {
                $shared = Invoke-RestMethod -Uri "https://nexorakit-forms.nexoraonesolution.com/api/presets/$cleanCode" -TimeoutSec 10
                if ($shared.apps) {
                    $catalog = Get-AppCatalog -RootPath $RootDir -OSFamily $targetOS.Family
                    foreach ($id in $shared.apps) {
                        $m = $catalog | Where-Object { $_.id -ieq $id } | Select-Object -First 1
                        if ($m) { [void]$queue.Add($m) }
                    }
                }
            } catch {
                Write-Status "Could not load share code '$cleanCode': $($_.Exception.Message)" -Level Warn
            }
        }
        if ($Preset) {
            $presetApps = Get-PresetApps -PresetName $Preset -RootPath $RootDir -OSFamily $targetOS.Family
            foreach ($a in $presetApps) { [void]$queue.Add($a) }
        }
        if ($Apps) {
            $catalog = Get-AppCatalog -RootPath $RootDir -OSFamily $targetOS.Family
            $ids = $Apps -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
            foreach ($id in $ids) {
                $match = $catalog | Where-Object { $_.id -ieq $id } | Select-Object -First 1
                if ($match) { [void]$queue.Add($match) } else { Write-Status "Unknown app ID '$id' skipped." -Level Warn }
            }
        }
        if ($queue.Count -gt 0) {
            $results = Invoke-AppInstallQueue -Apps @($queue)
            Show-InstallResultsTable -Results $results
        }
        if ($Tweaks -and (Test-Path -LiteralPath $Tweaks -PathType Leaf)) {
            $tCat = Get-TweaksCatalog -RootPath $RootDir
            $allTweaks = @($tCat.debloatTweaks) + @($tCat.privacyTweaks) + @($tCat.performanceTweaks)
            $reqIds = Get-Content -LiteralPath $Tweaks -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($tid in $reqIds) {
                $tw = $allTweaks | Where-Object { $_.id -eq $tid } | Select-Object -First 1
                if ($tw) {
                    $tr = Invoke-ApplyTweak -Tweak $tw -SkipRestorePoint
                    Write-Status "$($tr.Name): $($tr.Message)" -Level OK
                }
            }
        }
        return
    }

    if ($GUI) {
        . (Join-Path -Path $ScriptDir -ChildPath 'gui\GuiApp.ps1')
        Start-NexoraKitGui -RootDir $RootDir
        return
    }

    Show-NexoraBanner
    Show-SystemSummary -Summary $summary
    $targetOS = Select-TargetOS -DetectedSummary $summary -PresetOS $OS

    Show-MainMenu -Summary $summary -TargetOS $targetOS
} finally {
    if ($transcriptStarted) {
        try { Stop-Transcript | Out-Null } catch { }
    }
}
