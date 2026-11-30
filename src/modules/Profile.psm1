#requires -Version 5.1
Set-StrictMode -Version Latest

function Get-CurrentDnsPreset {
    [CmdletBinding()]
    param()

    try {
        $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
        if ($adapters.Count -eq 0) { return 'Automatic' }

        $dnsInfo = Get-DnsClientServerAddress -InterfaceIndex $adapters[0].ifIndex -AddressFamily IPv4 -ErrorAction Stop
        $servers = @($dnsInfo.ServerAddresses)
        if ($servers.Count -eq 0) { return 'Automatic' }

        $first = $servers[0]
        if ($first -eq '1.1.1.1' -or $first -eq '1.0.0.1') { return 'Cloudflare' }
        if ($first -eq '8.8.8.8' -or $first -eq '8.8.4.4') { return 'Google' }
        if ($first -eq '9.9.9.9' -or $first -eq '149.112.112.112') { return 'Quad9' }
        if ($first -eq '94.140.14.14' -or $first -eq '94.140.15.15') { return 'AdGuard' }
        return 'Automatic'
    } catch {
        return 'Automatic'
    }
}

function Resolve-SafeProfileChildPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProfileDir,
        [Parameter(Mandatory = $true)][string]$RelativeFile
    )

    if ([string]::IsNullOrWhiteSpace($RelativeFile)) {
        throw 'Manifest part file name cannot be empty.'
    }
    if ([System.IO.Path]::IsPathRooted($RelativeFile) -or $RelativeFile.Contains('..') -or $RelativeFile.Contains('/') -or $RelativeFile.Contains('\')) {
        throw "Unsafe manifest file path: $RelativeFile"
    }
    return (Join-Path -Path $ProfileDir -ChildPath $RelativeFile)
}

function Export-PCProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProfileDir,
        [string]$WifiPassword,
        [PSCustomObject]$Settings,
        [string]$StatePath,
        [string]$SettingsPath
    )

    if (-not [string]::IsNullOrEmpty($WifiPassword) -and $WifiPassword.Length -lt 8) {
        return [PSCustomObject]@{
            Success = $false
            Message = 'Wi-Fi backup password must be at least 8 characters.'
        }
    }

    if (-not (Test-Path -LiteralPath $ProfileDir)) {
        New-Item -ItemType Directory -Path $ProfileDir -Force | Out-Null
    }

    $parts = New-Object System.Collections.ArrayList

    # 1. Installed apps (winget export)
    $appsFile = Join-Path -Path $ProfileDir -ChildPath 'apps.json'
    try {
        $wg = Invoke-NativeTool -FilePath 'winget.exe' -ArgumentList @('export', '-o', $appsFile, '--accept-source-agreements')
        if ($wg.ExitCode -eq 0 -and (Test-Path -LiteralPath $appsFile -PathType Leaf)) {
            $hash = (Get-FileHash -LiteralPath $appsFile -Algorithm SHA256).Hash.ToLowerInvariant()
            $len = (Get-Item -LiteralPath $appsFile).Length
            [void]$parts.Add([PSCustomObject]@{
                id        = 'apps'
                label     = 'Installed Apps (winget)'
                file      = 'apps.json'
                sha256    = $hash
                sizeBytes = $len
                encrypted = $false
                summary   = 'Winget package list'
            })
        }
    } catch {
        # Winget may be unavailable in minimal environments; continue exporting other parts.
    }

    # 2. Encrypted Wi-Fi networks (optional, requires password)
    if (-not [string]::IsNullOrEmpty($WifiPassword)) {
        $wifiFile = Join-Path -Path $ProfileDir -ChildPath 'wifi.nxkwifi'
        $wifiRes = Export-WifiProfilesEncrypted -OutputFile $wifiFile -Password $WifiPassword
        if ($wifiRes.Success -and (Test-Path -LiteralPath $wifiFile -PathType Leaf)) {
            $hash = (Get-FileHash -LiteralPath $wifiFile -Algorithm SHA256).Hash.ToLowerInvariant()
            $len = (Get-Item -LiteralPath $wifiFile).Length
            [void]$parts.Add([PSCustomObject]@{
                id        = 'wifi'
                label     = 'Wi-Fi Networks (Encrypted)'
                file      = 'wifi.nxkwifi'
                sha256    = $hash
                sizeBytes = $len
                encrypted = $true
                summary   = "$($wifiRes.ProfileCount) network(s)"
            })
        }
    }

    # 3. Applied tweaks (from UndoState)
    $undoState = Read-UndoState -StatePath $StatePath
    $appliedIds = @($undoState.Keys | Sort-Object)
    $tweaksFile = Join-Path -Path $ProfileDir -ChildPath 'tweaks.json'
    $tweaksPayload = [PSCustomObject]@{ appliedIds = $appliedIds }
    $tweaksPayload | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $tweaksFile -Encoding UTF8
    $hash = (Get-FileHash -LiteralPath $tweaksFile -Algorithm SHA256).Hash.ToLowerInvariant()
    $len = (Get-Item -LiteralPath $tweaksFile).Length
    [void]$parts.Add([PSCustomObject]@{
        id        = 'tweaks'
        label     = 'Applied Tweaks'
        file      = 'tweaks.json'
        sha256    = $hash
        sizeBytes = $len
        encrypted = $false
        summary   = "$($appliedIds.Count) tweak(s)"
    })

    # 4. Power mode
    $powerMode = Get-PowerPlanMode
    $powerFile = Join-Path -Path $ProfileDir -ChildPath 'power.json'
    [PSCustomObject]@{ mode = $powerMode } | ConvertTo-Json -Depth 2 | Set-Content -LiteralPath $powerFile -Encoding UTF8
    $hash = (Get-FileHash -LiteralPath $powerFile -Algorithm SHA256).Hash.ToLowerInvariant()
    $len = (Get-Item -LiteralPath $powerFile).Length
    [void]$parts.Add([PSCustomObject]@{
        id        = 'power'
        label     = 'Power Mode'
        file      = 'power.json'
        sha256    = $hash
        sizeBytes = $len
        encrypted = $false
        summary   = $powerMode
    })

    # 5. DNS preset
    $dnsPreset = Get-CurrentDnsPreset
    $dnsFile = Join-Path -Path $ProfileDir -ChildPath 'dns.json'
    [PSCustomObject]@{ preset = $dnsPreset } | ConvertTo-Json -Depth 2 | Set-Content -LiteralPath $dnsFile -Encoding UTF8
    $hash = (Get-FileHash -LiteralPath $dnsFile -Algorithm SHA256).Hash.ToLowerInvariant()
    $len = (Get-Item -LiteralPath $dnsFile).Length
    [void]$parts.Add([PSCustomObject]@{
        id        = 'dns'
        label     = 'DNS Preset'
        file      = 'dns.json'
        sha256    = $hash
        sizeBytes = $len
        encrypted = $false
        summary   = $dnsPreset
    })

    # 6. NexoraOne Kit settings
    $currentSettings = Get-NexoraKitSettings -SettingsPath $SettingsPath
    $mergedSettings = [PSCustomObject]@{
        Theme           = if ($Settings -and $Settings.PSObject.Properties['theme'] -and $Settings.theme) { $Settings.theme } else { $currentSettings.Theme }
        AutoUpdateCheck = $currentSettings.AutoUpdateCheck
        StartPage       = if ($Settings -and $Settings.PSObject.Properties['startPage'] -and $Settings.startPage) { $Settings.startPage } else { 'dashboard' }
        HiddenPages     = if ($Settings -and $Settings.PSObject.Properties['hiddenPages'] -and $null -ne $Settings.hiddenPages) { @($Settings.hiddenPages) } else { @() }
    }
    $settingsFile = Join-Path -Path $ProfileDir -ChildPath 'settings.json'
    $mergedSettings | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $settingsFile -Encoding UTF8
    $hash = (Get-FileHash -LiteralPath $settingsFile -Algorithm SHA256).Hash.ToLowerInvariant()
    $len = (Get-Item -LiteralPath $settingsFile).Length
    [void]$parts.Add([PSCustomObject]@{
        id        = 'settings'
        label     = 'NexoraOne Kit Settings'
        file      = 'settings.json'
        sha256    = $hash
        sizeBytes = $len
        encrypted = $false
        summary   = "Theme: $($mergedSettings.Theme), Start: $($mergedSettings.StartPage)"
    })

    # Write manifest.json
    $manifest = [PSCustomObject]@{
        version      = '1.0'
        createdAt    = (Get-Date).ToUniversalTime().ToString('o')
        computerName = $env:COMPUTERNAME
        parts        = @($parts.ToArray())
    }
    $manifestPath = Join-Path -Path $ProfileDir -ChildPath 'manifest.json'
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

    return [PSCustomObject]@{
        Success      = $true
        ProfileDir   = $ProfileDir
        ManifestPath = $manifestPath
        PartCount    = $parts.Count
        Parts        = @($parts.ToArray())
        Message      = "Exported PC profile ($($parts.Count) parts) to $ProfileDir"
    }
}

function Get-PCProfileManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProfileDir
    )

    if (-not (Test-Path -LiteralPath $ProfileDir -PathType Container)) {
        return [PSCustomObject]@{
            valid        = $false
            error        = "Profile folder not found: $ProfileDir"
            version      = ''
            createdAt    = ''
            computerName = ''
            profileDir   = $ProfileDir
            parts        = @()
        }
    }

    $manifestPath = Join-Path -Path $ProfileDir -ChildPath 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        return [PSCustomObject]@{
            valid        = $false
            error        = 'manifest.json not found in selected folder.'
            version      = ''
            createdAt    = ''
            computerName = ''
            profileDir   = $ProfileDir
            parts        = @()
        }
    }

    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        return [PSCustomObject]@{
            valid        = $false
            error        = "Invalid manifest.json: $($_.Exception.Message)"
            version      = ''
            createdAt    = ''
            computerName = ''
            profileDir   = $ProfileDir
            parts        = @()
        }
    }

    $inspectedParts = New-Object System.Collections.ArrayList
    $allValid = $true
    $firstError = ''

    foreach ($p in @($manifest.parts)) {
        $partValid = $false
        $partError = ''
        try {
            $childPath = Resolve-SafeProfileChildPath -ProfileDir $ProfileDir -RelativeFile $p.file
            if (-not (Test-Path -LiteralPath $childPath -PathType Leaf)) {
                $partError = "Missing file: $($p.file)"
            } else {
                $actualHash = (Get-FileHash -LiteralPath $childPath -Algorithm SHA256).Hash.ToLowerInvariant()
                $expectedHash = ([string]$p.sha256).ToLowerInvariant()
                if ($actualHash -ne $expectedHash) {
                    $partError = "SHA-256 mismatch for $($p.file) (file was modified or corrupted)."
                } else {
                    $partValid = $true
                }
            }
        } catch {
            $partError = $_.Exception.Message
        }

        if (-not $partValid) {
            $allValid = $false
            if (-not $firstError) { $firstError = $partError }
        }

        [void]$inspectedParts.Add([PSCustomObject]@{
            id        = $p.id
            label     = $p.label
            file      = $p.file
            sha256    = $p.sha256
            sizeBytes = $p.sizeBytes
            encrypted = [bool]$p.encrypted
            summary   = $p.summary
            valid     = $partValid
            error     = $partError
        })
    }

    if ($inspectedParts.Count -eq 0) {
        $allValid = $false
        $firstError = 'Manifest contains no parts.'
    }

    return [PSCustomObject]@{
        valid        = $allValid
        error        = $firstError
        version      = $manifest.version
        createdAt    = $manifest.createdAt
        computerName = $manifest.computerName
        profileDir   = $ProfileDir
        parts        = @($inspectedParts.ToArray())
    }
}

function Import-PCProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProfileDir,
        [Parameter(Mandatory = $true)][string[]]$Parts,
        [string]$WifiPassword,
        [string]$RootDir,
        [string]$StatePath,
        [string]$SettingsPath
    )

    if (-not $Parts -or $Parts.Count -eq 0) {
        return [PSCustomObject]@{ Success = $false; Message = 'No profile parts selected to import.' }
    }

    $inspection = Get-PCProfileManifest -ProfileDir $ProfileDir
    if (-not $inspection.valid) {
        return [PSCustomObject]@{
            Success = $false
            Message = "Profile verification failed: $($inspection.error)"
        }
    }

    $partMap = @{}
    foreach ($p in $inspection.parts) {
        $partMap[$p.id] = $p
    }

    foreach ($req in $Parts) {
        if (-not $partMap.ContainsKey($req)) {
            return [PSCustomObject]@{ Success = $false; Message = "Requested part '$req' is not present in this profile." }
        }
        if (-not $partMap[$req].valid) {
            return [PSCustomObject]@{ Success = $false; Message = "Part '$req' failed SHA-256 verification: $($partMap[$req].error)" }
        }
    }

    if ($Parts -contains 'wifi' -and [string]::IsNullOrEmpty($WifiPassword)) {
        return [PSCustomObject]@{ Success = $false; Message = 'Wi-Fi password is required to import encrypted Wi-Fi networks.' }
    }

    $applied = New-Object System.Collections.ArrayList
    $importedSettings = $null

    foreach ($req in $Parts) {
        $meta = $partMap[$req]
        $filePath = Resolve-SafeProfileChildPath -ProfileDir $ProfileDir -RelativeFile $meta.file

        switch ($req) {
            'apps' {
                $wg = Invoke-NativeTool -FilePath 'winget.exe' -ArgumentList @('import', '-i', $filePath, '--accept-package-agreements', '--accept-source-agreements')
                if ($wg.ExitCode -ne 0) {
                    return [PSCustomObject]@{ Success = $false; Message = "App import failed: $($wg.Errors -join ' ')" }
                }
                [void]$applied.Add('apps')
            }
            'wifi' {
                $wr = Import-WifiProfilesEncrypted -BackupFile $filePath -Password $WifiPassword
                if (-not $wr.Success) {
                    return [PSCustomObject]@{ Success = $false; Message = $wr.Message }
                }
                [void]$applied.Add('wifi')
            }
            'tweaks' {
                $twData = Get-Content -LiteralPath $filePath -Raw -Encoding UTF8 | ConvertFrom-Json
                $ids = @($twData.appliedIds)
                if ($ids.Count -gt 0) {
                    if (-not $RootDir) {
                        $RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
                    }
                    $catalog = Get-TweaksCatalog -RootPath $RootDir
                    $byId = @{}
                    foreach ($c in $catalog) { $byId[$c.id] = $c }
                    foreach ($id in $ids) {
                        if ($byId.ContainsKey($id)) {
                            [void](Invoke-ApplyTweak -Tweak $byId[$id] -StatePath $StatePath -SkipRestorePoint)
                        }
                    }
                }
                [void]$applied.Add('tweaks')
            }
            'power' {
                $pwData = Get-Content -LiteralPath $filePath -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($pwData.mode -in @('Saver', 'Balanced', 'High', 'Ultimate')) {
                    $pr = Set-PowerPlanMode -Plan $pwData.mode
                    if (-not $pr.Success) {
                        return [PSCustomObject]@{ Success = $false; Message = $pr.Message }
                    }
                }
                [void]$applied.Add('power')
            }
            'dns' {
                $dnsData = Get-Content -LiteralPath $filePath -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($dnsData.preset -in @('Automatic', 'Cloudflare', 'Google', 'Quad9', 'AdGuard')) {
                    $dr = Set-DnsPreset -Preset $dnsData.preset
                    if (-not $dr.Success) {
                        return [PSCustomObject]@{ Success = $false; Message = $dr.Message }
                    }
                }
                [void]$applied.Add('dns')
            }
            'settings' {
                $sData = Get-Content -LiteralPath $filePath -Raw -Encoding UTF8 | ConvertFrom-Json
                $toSave = [PSCustomObject]@{
                    Theme           = if ($sData.Theme) { $sData.Theme } else { 'Dark' }
                    AutoUpdateCheck = if ($null -ne $sData.AutoUpdateCheck) { [bool]$sData.AutoUpdateCheck } else { $true }
                    LastUpdateCheck = ''
                }
                [void](Save-NexoraKitSettings -Settings $toSave -SettingsPath $SettingsPath)
                $importedSettings = $sData
                [void]$applied.Add('settings')
            }
        }
    }

    return [PSCustomObject]@{
        Success  = $true
        Applied  = @($applied.ToArray())
        Settings = $importedSettings
        Message  = "Imported $($applied.Count) profile part(s): $($applied -join ', ')"
    }
}

Export-ModuleMember -Function Export-PCProfile, Get-PCProfileManifest, Import-PCProfile, Get-CurrentDnsPreset
