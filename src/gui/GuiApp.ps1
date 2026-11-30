<#
.SYNOPSIS
    NexoraKit WPF GUI Controller.
.DESCRIPTION
    Loads MainWindow.xaml, applies Dark/Light theme, populates all 16 pages
    from shared NexoraKit modules, and executes long-running tasks in background
    runspaces so the UI never freezes.
#>

function Start-NexoraKitGui {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir
    )

    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Windows.Forms

    $xamlPath = Join-Path -Path $RootDir -ChildPath 'src\gui\MainWindow.xaml'
    [xml]$xaml = Get-Content -LiteralPath $xamlPath -Raw -Encoding UTF8
    $reader = New-Object System.Xml.XmlNodeReader $xaml
    $window = [Windows.Markup.XamlReader]::Load($reader)

    $icoPath = Join-Path -Path $RootDir -ChildPath 'assets\nexorakit.ico'
    if (Test-Path -LiteralPath $icoPath) {
        try { $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$icoPath) } catch { }
    }

    # Helper to find named controls
    $controls = @{}
    $xaml.SelectNodes('//*[@x:Name]', $(
        $ns = New-Object System.Xml.XmlNamespaceManager($xaml.NameTable)
        $ns.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
        $ns
    )) | ForEach-Object {
        $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
        $controls[$n] = $window.FindName($n)
    }

    $version  = Get-NexoraKitVersion -RootPath $RootDir
    $settings = Get-NexoraKitSettings
    $summary  = Get-SystemSummary -RootPath $RootDir
    $controls['TxtVersionBadge'].Text = " v$version"

    $script:currentTheme = $settings.Theme
    function Set-GuiTheme {
        param([string]$ThemeName)
        $script:currentTheme = $ThemeName
        $bc = New-Object System.Windows.Media.BrushConverter
        if ($ThemeName -eq 'Light') {
            $window.Resources['BgBrush']      = $bc.ConvertFromString('#F8FAFC')
            $window.Resources['SidebarBrush'] = $bc.ConvertFromString('#E2E8F0')
            $window.Resources['CardBrush']    = $bc.ConvertFromString('#FFFFFF')
            $window.Resources['TextBrush']    = $bc.ConvertFromString('#0F172A')
            $window.Resources['MutedBrush']   = $bc.ConvertFromString('#475569')
            $window.Resources['BorderBrush']  = $bc.ConvertFromString('#CBD5E1')
        } else {
            $window.Resources['BgBrush']      = $bc.ConvertFromString('#0F172A')
            $window.Resources['SidebarBrush'] = $bc.ConvertFromString('#111827')
            $window.Resources['CardBrush']    = $bc.ConvertFromString('#1E293B')
            $window.Resources['TextBrush']    = $bc.ConvertFromString('#F8FAFC')
            $window.Resources['MutedBrush']   = $bc.ConvertFromString('#94A3B8')
            $window.Resources['BorderBrush']  = $bc.ConvertFromString('#334155')
        }
    }
    Set-GuiTheme -ThemeName $settings.Theme

    function Write-GuiLog {
        param([string]$Message)
        $ts = Get-Date -Format 'HH:mm:ss'
        $controls['TxtLogOutput'].AppendText("[$ts] $Message`r`n")
        $controls['TxtLogOutput'].ScrollToEnd()
    }

    # Background runspace runner
    function Invoke-GuiBackgroundTask {
        param(
            [string]$StatusText,
            [scriptblock]$ScriptBlock,
            [hashtable]$Parameters = @{},
            [scriptblock]$OnComplete
        )

        $controls['TxtProgressStatus'].Text = $StatusText
        $controls['ProgressMain'].IsIndeterminate = $true
        Write-GuiLog $StatusText

        $ps = [powershell]::Create()
        [void]$ps.AddScript($ScriptBlock)
        foreach ($k in $Parameters.Keys) { [void]$ps.AddParameter($k, $Parameters[$k]) }
        $async = $ps.BeginInvoke()

        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(200)
        $timer.Add_Tick({
            if ($async.IsCompleted) {
                $timer.Stop()
                $controls['ProgressMain'].IsIndeterminate = $false
                $controls['ProgressMain'].Value = 100
                $controls['TxtProgressStatus'].Text = 'Ready'
                try {
                    $out = $ps.EndInvoke($async)
                    if ($OnComplete) { & $OnComplete $out $null }
                } catch {
                    Write-GuiLog "ERROR: $($_.Exception.Message)"
                    if ($OnComplete) { & $OnComplete $null $_.Exception }
                } finally {
                    $ps.Dispose()
                }
            }
        })
        $timer.Start()
    }

    # Sidebar navigation
    $pages = @('Home', 'InstallApps', 'UpdateApps', 'Debloat', 'Privacy', 'Cleanup', 'Repair',
               'Performance', 'Drivers', 'BackupMigration', 'WifiBackup', 'UsbMaker',
               'SystemReport', 'Licensing', 'Settings', 'About')

    foreach ($btn in $controls['SidebarNav'].Children) {
        $btn.Add_Click({
            param($sender, $e)
            $tag = $sender.Tag
            foreach ($p in $pages) {
                $ctrl = $controls["Page$p"]
                if ($ctrl) { $ctrl.Visibility = if ($p -eq $tag) { 'Visible' } else { 'Collapsed' } }
            }
        })
    }

    # Populate Home summary
    $controls['TxtHomeSummary'].Text = @(
        "OS           : $($summary.OSName) (Build $($summary.Build))"
        "Architecture : $($summary.Architecture)"
        "Free Disk    : $($summary.FreeDiskGB) GB"
        "winget       : $(if ($summary.WingetPresent) { "Yes ($($summary.WingetVersion))" } else { 'Missing' })"
        "Connectivity : $(if ($summary.OfflineMode) { 'Offline Pack' } elseif ($summary.IsOnline) { 'Online' } else { 'Offline' })"
        "Privileges   : $(if ($summary.IsAdmin) { 'Administrator' } else { 'Standard User' })"
    ) -join "`r`n"

    # Theme toggle
    $controls['BtnToggleTheme'].Add_Click({
        $next = if ($script:currentTheme -eq 'Dark') { 'Light' } else { 'Dark' }
        Set-GuiTheme -ThemeName $next
        $s = Get-NexoraKitSettings
        $s.Theme = $next
        [void](Save-NexoraKitSettings -Settings $s)
    })

    # Populate Install Apps
    $allApps = Get-AppCatalog -RootPath $RootDir -OSFamily 'windows'
    $appItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    foreach ($a in $allApps) {
        $appItems.Add([PSCustomObject]@{
            Id           = $a.id
            Name         = $a.name
            Category     = $a.category
            DisplayLabel = "$($a.name)  [$($a.category)] - $($a.description)"
            IsSelected   = $false
            Raw          = $a
        })
    }

    $cats = @('All') + @(Get-CatalogCategories -RootPath $RootDir -OSFamily 'windows')
    foreach ($c in $cats) { [void]$controls['CmbCategory'].Items.Add($c) }
    $controls['CmbCategory'].SelectedIndex = 0

    $presets = Get-BuiltInPresets -RootPath $RootDir
    foreach ($p in $presets) { [void]$controls['CmbPreset'].Items.Add($p.name) }
    if ($presets.Count -gt 0) { $controls['CmbPreset'].SelectedIndex = 0 }

    function Update-AppListFilter {
        $cat = $controls['CmbCategory'].SelectedItem
        $q   = $controls['TxtAppSearch'].Text.Trim()
        $view = New-Object System.Collections.ObjectModel.ObservableCollection[object]
        foreach ($item in $appItems) {
            $matchCat = ($cat -eq 'All' -or $item.Category -eq $cat)
            $matchQ   = (-not $q -or $item.Name -like "*$q*" -or $item.Id -like "*$q*")
            if ($matchCat -and $matchQ) { $view.Add($item) }
        }
        $controls['LstApps'].ItemsSource = $view
    }
    Update-AppListFilter
    $controls['CmbCategory'].Add_SelectionChanged({ Update-AppListFilter })
    $controls['TxtAppSearch'].Add_TextChanged({ Update-AppListFilter })

    $controls['BtnApplyPreset'].Add_Click({
        $pName = $controls['CmbPreset'].SelectedItem
        $pApps = Get-PresetApps -PresetName $pName -RootPath $RootDir -OSFamily 'windows'
        $pIds  = @($pApps | ForEach-Object { $_.id })
        foreach ($item in $appItems) { $item.IsSelected = ($pIds -contains $item.Id) }
        $controls['LstApps'].Items.Refresh()
        Write-GuiLog "Loaded preset '$pName' ($($pIds.Count) apps selected)."
    })

    $controls['BtnSavePreset'].Add_Click({
        $selIds = @($appItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Id })
        if ($selIds.Count -eq 0) {
            [System.Windows.MessageBox]::Show('Select at least one app first.', 'NexoraKit')
            return
        }
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Filter = 'JSON Preset (*.json)|*.json'
        $dlg.FileName = 'my-nexorakit-preset.json'
        if ($dlg.ShowDialog()) {
            Export-CustomPreset -Path $dlg.FileName -Name ([IO.Path]::GetFileNameWithoutExtension($dlg.FileName)) -AppIds $selIds | Out-Null
            Write-GuiLog "Saved custom preset to $($dlg.FileName)"
        }
    })

    $controls['BtnInstallSelected'].Add_Click({
        $selectedRaw = @($appItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        if ($selectedRaw.Count -eq 0) {
            [System.Windows.MessageBox]::Show('Please select at least one app to install.', 'NexoraKit')
            return
        }
        $modPath = Join-Path $RootDir 'src\modules\Install.psm1'
        Invoke-GuiBackgroundTask -StatusText "Installing $($selectedRaw.Count) selected app(s)..." -Parameters @{ Mod = $modPath; Apps = $selectedRaw } -ScriptBlock {
            param($Mod, $Apps)
            Import-Module $Mod -Force
            Invoke-AppInstallQueue -Apps $Apps
        } -OnComplete {
            param($res, $err)
            if ($err) { return }
            foreach ($r in $res) { Write-GuiLog "$($r.Name): $($r.Status) ($($r.Message))" }
        }
    })

    # Update All Apps
    $controls['BtnUpdateAllApps'].Add_Click({
        $modPath = Join-Path $RootDir 'src\modules\Install.psm1'
        Invoke-GuiBackgroundTask -StatusText 'Updating all installed apps...' -Parameters @{ Mod = $modPath } -ScriptBlock {
            param($Mod)
            Import-Module $Mod -Force
            Invoke-UpdateAllApps
        } -OnComplete {
            param($res, $err)
            if ($res) { Write-GuiLog $res.Message }
        }
    })

    # Debloat & Privacy
    $tCat = Get-TweaksCatalog -RootPath $RootDir
    $bloatItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    foreach ($b in (Get-InstalledBloatware -RootPath $RootDir)) {
        $bloatItems.Add([PSCustomObject]@{ Id = $b.Id; DisplayLabel = "$($b.Name) $(if ($b.Installed) { '[Installed]' } else { '[Not Installed]' })"; IsSelected = $false; Protected = $b.Protected })
    }
    $controls['LstBloatware'].ItemsSource = $bloatItems

    $privItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    foreach ($pt in $tCat.privacyTweaks) {
        $privItems.Add([PSCustomObject]@{ Id = $pt.id; DisplayLabel = "$($pt.name) - $($pt.description)"; IsSelected = $true; Raw = $pt })
    }
    $controls['LstPrivacyTweaks'].ItemsSource = $privItems

    $controls['BtnApplyAllDebloat'].Add_Click({
        $ans = [System.Windows.MessageBox]::Show('This will create a System Restore point and apply recommended debloat tweaks (Start ads, lock screen tips, Copilot/Recall, Bing search). All changes can be undone. Continue?', 'Confirm Debloat', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        $rp = New-NexoraRestorePoint -Description 'NexoraKit Pre-Debloat'
        Write-GuiLog $rp.Message
        foreach ($tw in $tCat.debloatTweaks) {
            $r = Invoke-ApplyTweak -Tweak $tw -SkipRestorePoint
            Write-GuiLog "$($r.Name): $($r.Message)"
        }
    })

    $controls['BtnRemoveSelectedBloat'].Add_Click({
        $ids = @($bloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Id })
        if ($ids.Count -eq 0) { [System.Windows.MessageBox]::Show('Select at least one Appx app.', 'NexoraKit'); return }
        $ans = [System.Windows.MessageBox]::Show("Remove $($ids.Count) selected Appx package(s)? They can be reinstalled from Microsoft Store.", 'Confirm Appx Removal', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
        $res = Remove-SelectedBloatware -PackageNames $ids
        foreach ($r in $res) { Write-GuiLog "$($r.Id): $($r.Status) - $($r.Message)" }
    })

    $controls['BtnRemoveOneDrive'].Add_Click({
        $ans = [System.Windows.MessageBox]::Show('Ensure your OneDrive files are synced first! Uninstall OneDrive?', 'Confirm OneDrive Uninstall', 'YesNo', 'Warning')
        if ($ans -eq 'Yes') { Write-GuiLog (Remove-OneDriveClient).Message }
    })

    $undoHandler = {
        $ans = [System.Windows.MessageBox]::Show('Revert all applied NexoraKit tweaks to their original values?', 'Undo All Tweaks', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        foreach ($u in (Invoke-UndoAllTweaks)) { Write-GuiLog "$($u.Id): $($u.Message)" }
    }
    $controls['BtnUndoAllDebloat'].Add_Click($undoHandler)
    $controls['BtnUndoPrivacy'].Add_Click($undoHandler)

    $controls['BtnApplyAllPrivacy'].Add_Click({
        $ans = [System.Windows.MessageBox]::Show('Create a restore point and apply all privacy tweaks? Every setting can be undone.', 'Confirm Privacy Tweaks', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        Write-GuiLog (New-NexoraRestorePoint -Description 'NexoraKit Pre-Privacy').Message
        foreach ($tw in $tCat.privacyTweaks) { Write-GuiLog (Invoke-ApplyTweak -Tweak $tw -SkipRestorePoint).Name }
    })
    $controls['BtnApplySelectedPrivacy'].Add_Click({
        $sel = @($privItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        if ($sel.Count -eq 0) { return }
        $ans = [System.Windows.MessageBox]::Show("Apply $($sel.Count) privacy tweak(s)? All changes can be undone.", 'Confirm Privacy Tweaks', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        Write-GuiLog (New-NexoraRestorePoint -Description 'NexoraKit Pre-Privacy').Message
        foreach ($tw in $sel) { Write-GuiLog (Invoke-ApplyTweak -Tweak $tw -SkipRestorePoint).Name }
    })

    # Cleanup
    $runCleanup = {
        param($browsers, $recycle, $prefetch, $dism)
        $mod = Join-Path $RootDir 'src\modules\Cleanup.psm1'
        Invoke-GuiBackgroundTask -StatusText 'Running system cleanup...' -Parameters @{ Mod = $mod; B = $browsers; R = $recycle; P = $prefetch; D = $dism } -ScriptBlock {
            param($Mod, $B, $R, $P, $D)
            Import-Module $Mod -Force
            Invoke-SystemCleanup -IncludeBrowsers:$B -IncludeRecycleBin:$R -IncludePrefetch:$P -IncludeDISM:$D
        } -OnComplete {
            param($res, $err)
            if (-not $res) { return }
            $tot = 0
            foreach ($i in $res) { $tot += $i.FreedMB; Write-GuiLog "$($i.Item): $($i.FreedMB) MB ($($i.Status))" }
            Write-GuiLog "Total space freed: $([math]::Round($tot, 2)) MB"
        }
    }
    $controls['BtnRunCleanup'].Add_Click({
        & $runCleanup ([bool]$controls['ChkCleanBrowsers'].IsChecked) ([bool]$controls['ChkCleanRecycle'].IsChecked) ([bool]$controls['ChkCleanPrefetch'].IsChecked) ([bool]$controls['ChkCleanDism'].IsChecked)
    })
    $controls['BtnHomeQuickCleanup'].Add_Click({ & $runCleanup $true $false $false $false })
    $controls['BtnHomeQuickOffice'].Add_Click({
        $controls['CmbPreset'].SelectedItem = 'Office PC'
        $pApps = Get-PresetApps -PresetName 'office' -RootPath $RootDir -OSFamily 'windows'
        $modPath = Join-Path $RootDir 'src\modules\Install.psm1'
        Invoke-GuiBackgroundTask -StatusText 'Installing Office PC Preset...' -Parameters @{ Mod = $modPath; Apps = $pApps } -ScriptBlock {
            param($Mod, $Apps); Import-Module $Mod -Force; Invoke-AppInstallQueue -Apps $Apps
        } -OnComplete { param($res, $err) if ($res) { foreach ($r in $res) { Write-GuiLog "$($r.Name): $($r.Status)" } } }
    })

    # Repair
    $wireRepair = {
        param($btnName, $funcName, $label)
        $controls[$btnName].Add_Click({
            $ans = [System.Windows.MessageBox]::Show("Run $label?", 'Confirm System Repair', 'YesNo', 'Question')
            if ($ans -ne 'Yes') { return }
            $mod = Join-Path $RootDir 'src\modules\Repair.psm1'
            Invoke-GuiBackgroundTask -StatusText "Running $label..." -Parameters @{ Mod = $mod; Fn = $funcName } -ScriptBlock {
                param($Mod, $Fn); Import-Module $Mod -Force; & $Fn
            } -OnComplete {
                param($res, $err)
                if ($res) { Write-GuiLog "$($res.Task): $($res.Message)" }
            }
        }.GetNewClosure())
    }
    & $wireRepair 'BtnRepSfc'     'Invoke-SfcScan'             'SFC /scannow'
    & $wireRepair 'BtnRepDism'    'Invoke-DismRestoreHealth'   'DISM /RestoreHealth'
    & $wireRepair 'BtnRepWU'      'Invoke-WindowsUpdateReset'  'Windows Update Reset'
    & $wireRepair 'BtnRepNet'     'Invoke-NetworkReset'        'Network Stack Reset'
    & $wireRepair 'BtnRepStore'   'Invoke-StoreReset'          'Microsoft Store Reset'
    & $wireRepair 'BtnRepSpooler' 'Invoke-PrintSpoolerFix'     'Print Spooler Fix'
    & $wireRepair 'BtnRepSearch'  'Invoke-SearchIndexRebuild'  'Search Index Rebuild'

    # Performance
    $controls['BtnPlanBalanced'].Add_Click({ Write-GuiLog (Set-PowerPlanMode -Plan 'Balanced').Message })
    $controls['BtnPlanHigh'].Add_Click({ Write-GuiLog (Set-PowerPlanMode -Plan 'High').Message })
    $controls['BtnPlanUltimate'].Add_Click({ Write-GuiLog (Set-PowerPlanMode -Plan 'Ultimate').Message })
    $controls['BtnPerfTweaks'].Add_Click({
        Write-GuiLog (New-NexoraRestorePoint -Description 'NexoraKit Pre-Performance').Message
        foreach ($tw in $tCat.performanceTweaks) { Write-GuiLog (Invoke-ApplyTweak -Tweak $tw -SkipRestorePoint).Name }
    })

    # Drivers
    $controls['BtnDriversBackup'].Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($fbd.ShowDialog() -eq 'OK') {
            Write-GuiLog (Export-DriversBackup -DestinationFolder $fbd.SelectedPath).Message
        }
    })
    $controls['BtnDriversRestore'].Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($fbd.ShowDialog() -eq 'OK') {
            Write-GuiLog (Import-DriversRestore -SourceFolder $fbd.SelectedPath).Message
        }
    })
    $controls['BtnDriversWU'].Add_Click({ Open-OptionalDriverUpdates | Out-Null })

    # Backup & Migration
    $controls['BtnCreateMigration'].Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($fbd.ShowDialog() -ne 'OK') { return }
        $folders = @()
        if ($controls['ChkMigDesktop'].IsChecked)   { $folders += 'Desktop' }
        if ($controls['ChkMigDocuments'].IsChecked) { $folders += 'Documents' }
        if ($controls['ChkMigDownloads'].IsChecked) { $folders += 'Downloads' }
        if ($controls['ChkMigPictures'].IsChecked)  { $folders += 'Pictures' }
        $bm  = [bool]$controls['ChkMigBookmarks'].IsChecked
        $app = [bool]$controls['ChkMigApps'].IsChecked
        $drv = [bool]$controls['ChkMigDrivers'].IsChecked
        $mod = Join-Path $RootDir 'src\modules\Backup.psm1'
        $drvMod = Join-Path $RootDir 'src\modules\Drivers.psm1'
        Invoke-GuiBackgroundTask -StatusText 'Creating migration pack...' -Parameters @{ Mod = $mod; DrvMod = $drvMod; Dest = $fbd.SelectedPath; F = $folders; Bm = $bm; App = $app; Drv = $drv } -ScriptBlock {
            param($Mod, $DrvMod, $Dest, $F, $Bm, $App, $Drv)
            Import-Module $DrvMod -Force; Import-Module $Mod -Force
            New-MigrationPack -DestinationRoot $Dest -Folders $F -IncludeBookmarks:$Bm -IncludeAppsList:$App -IncludeDrivers:$Drv
        } -OnComplete { param($res, $err) if ($res) { Write-GuiLog $res.Message } }
    })
    $controls['BtnRestoreMigration'].Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($fbd.ShowDialog() -ne 'OK') { return }
        $ans = [System.Windows.MessageBox]::Show("Restore files, bookmarks, and apps from $($fbd.SelectedPath)?", 'Confirm Restore', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        $mod = Join-Path $RootDir 'src\modules\Backup.psm1'
        Invoke-GuiBackgroundTask -StatusText 'Restoring migration pack...' -Parameters @{ Mod = $mod; Src = $fbd.SelectedPath } -ScriptBlock {
            param($Mod, $Src); Import-Module $Mod -Force
            Restore-MigrationPack -PackRoot $Src -RestoreApps
        } -OnComplete { param($res, $err) if ($res) { Write-GuiLog $res.Message } }
    })

    # Wi-Fi Backup
    $controls['BtnExportWifi'].Add_Click({
        $pw = $controls['TxtWifiPassword'].Password
        if ($pw.Length -lt 6) { [System.Windows.MessageBox]::Show('Enter a password (at least 6 characters).', 'NexoraKit'); return }
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Filter = 'NexoraKit Encrypted Wi-Fi (*.nxkwifi)|*.nxkwifi'
        $dlg.FileName = "wifi-backup-$($env:COMPUTERNAME).nxkwifi"
        if ($dlg.ShowDialog()) {
            $r = Export-WifiProfilesEncrypted -OutputFile $dlg.FileName -Password $pw
            Write-GuiLog $r.Message
        }
    })
    $controls['BtnImportWifi'].Add_Click({
        $pw = $controls['TxtWifiPassword'].Password
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'NexoraKit Encrypted Wi-Fi (*.nxkwifi)|*.nxkwifi'
        if ($dlg.ShowDialog()) {
            $r = Import-WifiProfilesEncrypted -BackupFile $dlg.FileName -Password $pw
            Write-GuiLog $r.Message
        }
    })

    # USB Maker
    $refreshUsb = {
        $controls['CmbUsbDisks'].Items.Clear()
        foreach ($d in (Get-RemovableUsbDisks)) {
            [void]$controls['CmbUsbDisks'].Items.Add("Disk $($d.Number) - $($d.FriendlyName) ($($d.SizeGB) GB)")
        }
        if ($controls['CmbUsbDisks'].Items.Count -gt 0) { $controls['CmbUsbDisks'].SelectedIndex = 0 }
    }
    & $refreshUsb
    $controls['BtnRefreshUsb'].Add_Click($refreshUsb)
    $controls['BtnGetOfficialIso'].Add_Click({ Open-MicrosoftIsoDownloadPage })
    $controls['BtnBrowseIso'].Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'Windows ISO (*.iso)|*.iso'
        if ($dlg.ShowDialog()) { $controls['TxtIsoPath'].Text = $dlg.FileName }
    })
    $controls['BtnCreateUsb'].Add_Click({
        $sel = $controls['CmbUsbDisks'].SelectedItem
        if (-not $sel -or $sel -notmatch '^Disk (\d+)') { [System.Windows.MessageBox]::Show('Select a removable USB drive.', 'NexoraKit'); return }
        $dNum = [int]$Matches[1]
        $confNum = -1
        [void][int]::TryParse($controls['TxtConfirmDiskNum'].Text.Trim(), [ref]$confNum)
        if ($dNum -ne $confNum) { [System.Windows.MessageBox]::Show("Type $dNum in the confirmation box to proceed.", 'Confirmation Required'); return }
        $ans = [System.Windows.MessageBox]::Show("ALL DATA on Disk $dNum will be permanently erased! Continue?", 'Confirm USB Format', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
        $mod = Join-Path $RootDir 'src\modules\UsbMaker.psm1'
        $iso = $controls['TxtIsoPath'].Text
        Invoke-GuiBackgroundTask -StatusText "Creating bootable Windows USB on Disk $dNum..." -Parameters @{ Mod = $mod; Iso = $iso; D = $dNum; C = $confNum } -ScriptBlock {
            param($Mod, $Iso, $D, $C); Import-Module $Mod -Force
            New-WindowsInstallUsb -IsoPath $Iso -DiskNumber $D -ConfirmDiskNumber $C
        } -OnComplete { param($res, $err) if ($res) { Write-GuiLog $res.Message } }
    })

    # System Report
    $exportReportHandler = {
        $tech = $controls['TxtTechName'].Text
        $res = Export-SystemReportHtml -TechnicianName $tech
        Write-GuiLog "HTML Report saved to $($res.Path)"
        Start-Process $res.Path
    }
    $controls['BtnExportHtmlReport'].Add_Click($exportReportHandler)
    $controls['BtnHomeReport'].Add_Click($exportReportHandler)
    $controls['BtnExportBattery'].Add_Click({
        $br = Export-BatteryReportHtml
        Write-GuiLog "Battery Report: $($br.Path)"
        if ($br.Success) { Start-Process $br.Path }
    })

    # Licensing
    $controls['BtnRefreshLicense'].Add_Click({
        $w = Get-WindowsLicenseStatus
        $o = Get-OfficeLicenseStatus
        $controls['TxtLicenseStatus'].Text = "Windows: $($w.Product) -> $($w.Status)`r`nOffice : $($o.Details)"
    })
    $controls['BtnApplyProductKey'].Add_Click({
        $r = Set-WindowsProductKey -ProductKey $controls['TxtProductKey'].Text
        Write-GuiLog $r.Message
        [System.Windows.MessageBox]::Show($r.Message, 'Licensing')
    })
    $controls['BtnOpenActivationSettings'].Add_Click({ Open-ActivationSettings })
    $controls['BtnOpenMsPurchase'].Add_Click({ Open-MicrosoftPurchasePage })

    # Settings, Install on PC, Auto-Update
    $controls['ChkAutoUpdate'].IsChecked = $settings.AutoUpdateCheck
    $controls['BtnSaveSettings'].Add_Click({
        $s = Get-NexoraKitSettings
        $s.AutoUpdateCheck = [bool]$controls['ChkAutoUpdate'].IsChecked
        [void](Save-NexoraKitSettings -Settings $s)
        Write-GuiLog 'Settings saved.'
    })

    $installOnPcHandler = {
        $ans = [System.Windows.MessageBox]::Show("Install the NexoraKit command line to %ProgramFiles%\NexoraKit CLI, add Start Menu/Desktop shortcuts, register 'nexorakit' on PATH, and add to Installed Apps?", 'Install NexoraKit', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        $r = Install-NexoraKitOnPC -SourceRoot $RootDir -CreateDesktopShortcut
        Write-GuiLog $r.Message
        [System.Windows.MessageBox]::Show($r.Message, 'NexoraKit Installed')
    }
    $controls['BtnHomeInstallOnPC'].Add_Click($installOnPcHandler)
    $controls['BtnSettingsInstallPC'].Add_Click($installOnPcHandler)

    $controls['BtnSettingsUninstallPC'].Add_Click({
        $ans = [System.Windows.MessageBox]::Show('Uninstall NexoraKit from this PC?', 'Confirm Uninstall', 'YesNo', 'Warning')
        if ($ans -eq 'Yes') {
            $uScript = Join-Path $RootDir 'Uninstall.ps1'
            if (Test-Path -LiteralPath $uScript) {
                Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$uScript`"")
                $window.Close()
            }
        }
    })

    $controls['BtnCheckUpdatesNow'].Add_Click({
        $u = Test-UpdateAvailable -RootPath $RootDir -Force
        if ($u.UpdateAvailable) {
            $controls['BtnUpdateAvailable'].Visibility = 'Visible'
            $controls['BtnUpdateAvailable'].Content = "Update to v$($u.LatestVersion)"
            Write-GuiLog "Update available: v$($u.LatestVersion)"
        } else {
            Write-GuiLog "No update available (current v$($u.CurrentVersion))."
        }
    })

    $controls['BtnUpdateAvailable'].Add_Click({
        $r = Invoke-SelfUpdate
        Write-GuiLog $r.Message
        [System.Windows.MessageBox]::Show($r.Message, 'NexoraKit Update')
    })

    # About & Contact
    $controls['BtnContactSupport'].Add_Click({
        $osEnc = [Uri]::EscapeDataString($summary.OSName)
        $vEnc  = [Uri]::EscapeDataString($version)
        Start-Process "https://nexorakit.nexoraonesolution.com/contact?version=$vEnc&os=$osEnc"
    })
    $controls['BtnOpenWebsite'].Add_Click({ Start-Process 'https://nexorakit.nexoraonesolution.com' })

    # Check for update on launch (at most once per day)
    $updateCheck = Test-UpdateAvailable -RootPath $RootDir
    if ($updateCheck.UpdateAvailable) {
        $controls['BtnUpdateAvailable'].Visibility = 'Visible'
        $controls['BtnUpdateAvailable'].Content = "Update to v$($updateCheck.LatestVersion)"
        Write-GuiLog "Update available: v$($updateCheck.LatestVersion)"
    }

    [void]$window.ShowDialog()
}
