<#
.SYNOPSIS
    NexoraKit PC Health Score, Security Audit, Before/After Snapshots & Hardware Recommendations.
#>

function Get-PCHealthScore {
    [CmdletBinding()]
    param()

    $score = 100
    $issues = New-Object System.Collections.ArrayList

    # 1. Free disk space on system drive
    $freeGB = 0
    try {
        $drv = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':') } else { 'C' }
        $freeGB = [math]::Round((Get-PSDrive -Name $drv -ErrorAction Stop).Free / 1GB, 1)
        if ($freeGB -lt 10) {
            $score -= 20
            [void]$issues.Add([PSCustomObject]@{ Id = 'low-disk'; Severity = 'Red'; Message = "Low disk space ($freeGB GB free)" })
        } elseif ($freeGB -lt 25) {
            $score -= 10
            [void]$issues.Add([PSCustomObject]@{ Id = 'med-disk'; Severity = 'Amber'; Message = "Moderate disk space ($freeGB GB free)" })
        }
    } catch { $freeGB = 0 }

    # 2. Temp folder size
    $tempMB = 0
    try {
        $sum = (Get-ChildItem -LiteralPath $env:TEMP -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        $tempMB = if ($sum) { [math]::Round($sum / 1MB, 1) } else { 0 }
        if ($tempMB -gt 1024) {
            $score -= 10
            [void]$issues.Add([PSCustomObject]@{ Id = 'large-temp'; Severity = 'Amber'; Message = "User Temp folder is $tempMB MB" })
        }
    } catch { $tempMB = 0 }

    # 3. Defender real-time protection
    $defenderOk = $true
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        if (-not $mp.RealTimeProtectionEnabled) {
            $defenderOk = $false
            $score -= 20
            [void]$issues.Add([PSCustomObject]@{ Id = 'defender-off'; Severity = 'Red'; Message = 'Windows Defender Real-Time Protection is OFF' })
        }
    } catch { $defenderOk = $true }

    # 4. Firewall
    $fwOk = $true
    try {
        $fw = Get-NetFirewallProfile -ErrorAction Stop | Where-Object { $_.Enabled -eq $false }
        if ($fw) {
            $fwOk = $false
            $score -= 15
            [void]$issues.Add([PSCustomObject]@{ Id = 'fw-off'; Severity = 'Red'; Message = 'One or more Windows Firewall profiles are disabled' })
        }
    } catch { $fwOk = $true }

    # 5. Startup apps count
    $startupCount = 0
    try {
        if (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run') {
            $startupCount += (Get-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run').Property.Count
        }
        if ($startupCount -gt 10) {
            $score -= 10
            [void]$issues.Add([PSCustomObject]@{ Id = 'high-startup'; Severity = 'Amber'; Message = "High startup app count ($startupCount)" })
        }
    } catch { $startupCount = 0 }

    $score = [math]::Max(0, [math]::Min(100, $score))
    return [PSCustomObject]@{
        Score        = $score
        FreeDiskGB   = $freeGB
        TempMB       = $tempMB
        DefenderOK   = $defenderOk
        FirewallOK   = $fwOk
        StartupCount = $startupCount
        Issues       = @($issues)
        Timestamp    = (Get-Date).ToString('o')
    }
}

function Compare-HealthSnapshots {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Before,
        [Parameter(Mandatory = $true)][PSCustomObject]$After
    )

    return [PSCustomObject]@{
        ScoreDelta    = ($After.Score - $Before.Score)
        DiskFreedGB   = [math]::Round(($After.FreeDiskGB - $Before.FreeDiskGB), 2)
        TempReducedMB = [math]::Round(($Before.TempMB - $After.TempMB), 2)
        BeforeScore   = $Before.Score
        AfterScore    = $After.Score
    }
}

function Invoke-FixAllSafeIssues {
    [CmdletBinding()]
    param([string]$RootPath)

    $before = Get-PCHealthScore
    $cleanupMod = Join-Path -Path $PSScriptRoot -ChildPath 'Cleanup.psm1'
    if (Test-Path -LiteralPath $cleanupMod) {
        Import-Module $cleanupMod -Force
        [void](Invoke-SystemCleanup)
    }

    try { Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction SilentlyContinue } catch { Write-Verbose 'Defender unchanged' }
    try { Set-NetFirewallProfile -Profile Domain,Public,Private -Enabled True -ErrorAction SilentlyContinue } catch { Write-Verbose 'Firewall unchanged' }

    $after = Get-PCHealthScore
    return [PSCustomObject]@{
        Success    = $true
        Comparison = (Compare-HealthSnapshots -Before $before -After $after)
        Message    = "Safe fixes applied. Health Score: $($before.Score) -> $($after.Score)"
    }
}

function Get-SecurityAudit {
    [CmdletBinding()]
    param()

    $checks = New-Object System.Collections.ArrayList

    # Defender
    $defStatus = 'Amber'; $defMsg = 'Unable to query Defender'
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $defStatus = if ($mp.RealTimeProtectionEnabled) { 'Green' } else { 'Red' }
        $defMsg = "RealTimeProtection=$($mp.RealTimeProtectionEnabled), SigAge=$($mp.AntivirusSignatureAge)d"
    } catch { $defMsg = 'Defender status unavailable' }
    [void]$checks.Add([PSCustomObject]@{ Check = 'Windows Defender'; Status = $defStatus; Details = $defMsg })

    # Firewall
    $fwStatus = 'Green'; $fwMsg = 'All profiles enabled'
    try {
        $off = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled })
        if ($off.Count -gt 0) { $fwStatus = 'Red'; $fwMsg = "Disabled: $(($off.Name) -join ', ')" }
    } catch { $fwStatus = 'Amber'; $fwMsg = 'Firewall status unavailable' }
    [void]$checks.Add([PSCustomObject]@{ Check = 'Windows Firewall'; Status = $fwStatus; Details = $fwMsg })

    # BitLocker
    $blStatus = 'Amber'; $blMsg = 'Not encrypted or unsupported edition'
    try {
        $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
        if ($bl.ProtectionStatus -eq 'On') { $blStatus = 'Green'; $blMsg = 'BitLocker Protection On' }
    } catch { $blMsg = 'BitLocker unavailable' }
    [void]$checks.Add([PSCustomObject]@{ Check = 'BitLocker'; Status = $blStatus; Details = $blMsg })

    # Secure Boot
    $sbStatus = 'Amber'; $sbMsg = 'Legacy BIOS or unsupported'
    try {
        if (Confirm-SecureBootUEFI -ErrorAction Stop) { $sbStatus = 'Green'; $sbMsg = 'Secure Boot Enabled' }
        else { $sbStatus = 'Red'; $sbMsg = 'Secure Boot Disabled' }
    } catch { $sbMsg = 'Secure Boot check unavailable' }
    [void]$checks.Add([PSCustomObject]@{ Check = 'Secure Boot'; Status = $sbStatus; Details = $sbMsg })

    # TPM
    $tpmStatus = 'Amber'; $tpmMsg = 'TPM not detected'
    try {
        $tpm = Get-Tpm -ErrorAction Stop
        if ($tpm.TpmReady) { $tpmStatus = 'Green'; $tpmMsg = 'TPM Ready' }
    } catch { $tpmMsg = 'TPM query unavailable' }
    [void]$checks.Add([PSCustomObject]@{ Check = 'TPM'; Status = $tpmStatus; Details = $tpmMsg })

    # SMBv1
    $smbStatus = 'Green'; $smbMsg = 'SMBv1 disabled'
    try {
        $smb = Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -ErrorAction Stop
        if ($smb.State -eq 'Enabled') { $smbStatus = 'Red'; $smbMsg = 'SMBv1 is Enabled (insecure)' }
    } catch { $smbMsg = 'SMBv1 disabled/absent' }
    [void]$checks.Add([PSCustomObject]@{ Check = 'SMBv1 Protocol'; Status = $smbStatus; Details = $smbMsg })

    return @($checks)
}

function Get-HardwareRecommendations {
    [CmdletBinding()]
    param()

    $recs = New-Object System.Collections.ArrayList
    $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    $mfg  = if ($cs) { $cs.Manufacturer } else { '' }

    $gpuText = ($gpus -join ' ')
    if ($gpuText -match 'NVIDIA') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'NVIDIA GPU'; Tool = 'NVIDIA App'; WingetId = 'Nvidia.GeForceExperience'; Url = 'https://www.nvidia.com/en-us/software/nvidia-app/' })
    }
    if ($gpuText -match 'AMD|Radeon') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'AMD GPU'; Tool = 'AMD Software: Adrenalin Edition'; WingetId = ''; Url = 'https://www.amd.com/en/support' })
    }
    if ($gpuText -match 'Intel') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'Intel Graphics'; Tool = 'Intel Driver & Support Assistant'; WingetId = 'Intel.IntelDriverAndSupportAssistant'; Url = 'https://www.intel.com/content/www/us/en/support/detect.html' })
    }

    if ($mfg -match 'Dell') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'Dell PC'; Tool = 'Dell Command Update'; WingetId = 'Dell.CommandUpdate'; Url = 'https://www.dell.com/support' })
    } elseif ($mfg -match 'Lenovo') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'Lenovo PC'; Tool = 'Lenovo Vantage / System Update'; WingetId = 'Lenovo.SystemUpdate'; Url = 'https://support.lenovo.com/' })
    } elseif ($mfg -match 'HP|Hewlett') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'HP PC'; Tool = 'HP Support Assistant'; WingetId = ''; Url = 'https://support.hp.com/' })
    } elseif ($mfg -match 'ASUS') {
        [void]$recs.Add([PSCustomObject]@{ Hardware = 'ASUS PC'; Tool = 'ASUS MyASUS'; WingetId = '9N7R5S6B0ZZH'; Url = 'https://www.asus.com/support/' })
    }

    return @($recs)
}

Export-ModuleMember -Function @(
    'Get-PCHealthScore',
    'Compare-HealthSnapshots',
    'Invoke-FixAllSafeIssues',
    'Get-SecurityAudit',
    'Get-HardwareRecommendations'
)
