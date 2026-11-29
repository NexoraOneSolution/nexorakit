<#
.SYNOPSIS
    NexoraKit System Repair Module.
.DESCRIPTION
    Provides SFC, DISM RestoreHealth, Windows Update reset, Network reset,
    Microsoft Store reset, Print Spooler fix, and Search Index rebuild.
#>

function Invoke-SfcScan {
    [CmdletBinding()]
    param()

    & sfc.exe /scannow
    $code = $LASTEXITCODE
    return [PSCustomObject]@{
        Task              = 'System File Checker (SFC)'
        Success           = ($code -eq 0)
        RebootRecommended = $true
        Message           = "sfc /scannow exited with code $code"
    }
}

function Invoke-DismRestoreHealth {
    [CmdletBinding()]
    param()

    & dism.exe /Online /Cleanup-Image /RestoreHealth
    $code = $LASTEXITCODE
    return [PSCustomObject]@{
        Task              = 'DISM RestoreHealth'
        Success           = ($code -eq 0)
        RebootRecommended = $true
        Message           = "DISM /RestoreHealth exited with code $code"
    }
}

function Invoke-WindowsUpdateReset {
    [CmdletBinding()]
    param()

    $services = @('wuauserv', 'bits', 'cryptsvc', 'msiserver')
    foreach ($svc in $services) {
        Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $sd = Join-Path $env:SystemRoot 'SoftwareDistribution'
    $cr = Join-Path $env:SystemRoot 'System32\catroot2'

    if (Test-Path -LiteralPath $sd) {
        Rename-Item -LiteralPath $sd -NewName "SoftwareDistribution.bak.$stamp" -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath $cr) {
        Rename-Item -LiteralPath $cr -NewName "catroot2.bak.$stamp" -ErrorAction SilentlyContinue
    }

    foreach ($svc in $services) {
        Start-Service -Name $svc -ErrorAction SilentlyContinue
    }

    return [PSCustomObject]@{
        Task              = 'Windows Update Reset'
        Success           = $true
        RebootRecommended = $true
        Message           = 'Windows Update services and caches reset.'
    }
}

function Invoke-NetworkReset {
    [CmdletBinding()]
    param()

    & netsh.exe winsock reset | Out-Null
    & netsh.exe int ip reset | Out-Null
    & ipconfig.exe /flushdns | Out-Null

    return [PSCustomObject]@{
        Task              = 'Network Stack Reset'
        Success           = $true
        RebootRecommended = $true
        Message           = 'Winsock, IP stack, and DNS cache reset. Reboot recommended.'
    }
}

function Invoke-StoreReset {
    [CmdletBinding()]
    param()

    try {
        Start-Process -FilePath 'wsreset.exe' -WindowStyle Hidden -ErrorAction Stop
        return [PSCustomObject]@{
            Task              = 'Microsoft Store Reset'
            Success           = $true
            RebootRecommended = $false
            Message           = 'wsreset.exe launched to clear Store cache.'
        }
    } catch {
        return [PSCustomObject]@{
            Task              = 'Microsoft Store Reset'
            Success           = $false
            RebootRecommended = $false
            Message           = $_.Exception.Message
        }
    }
}

function Invoke-PrintSpoolerFix {
    [CmdletBinding()]
    param()

    Stop-Service -Name 'Spooler' -Force -ErrorAction SilentlyContinue
    $printersDir = Join-Path $env:SystemRoot 'System32\spool\PRINTERS'
    if (Test-Path -LiteralPath $printersDir) {
        Get-ChildItem -LiteralPath $printersDir -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    Start-Service -Name 'Spooler' -ErrorAction SilentlyContinue

    return [PSCustomObject]@{
        Task              = 'Print Spooler Fix'
        Success           = $true
        RebootRecommended = $false
        Message           = 'Cleared stuck print jobs and restarted Print Spooler.'
    }
}

function Invoke-SearchIndexRebuild {
    [CmdletBinding()]
    param()

    Stop-Service -Name 'WSearch' -Force -ErrorAction SilentlyContinue
    $edb = Join-Path $env:ProgramData 'Microsoft\Search\Data\Applications\Windows\Windows.edb'
    if (Test-Path -LiteralPath $edb) {
        Remove-Item -LiteralPath $edb -Force -ErrorAction SilentlyContinue
    }
    Start-Service -Name 'WSearch' -ErrorAction SilentlyContinue

    return [PSCustomObject]@{
        Task              = 'Search Index Rebuild'
        Success           = $true
        RebootRecommended = $false
        Message           = 'Windows Search index reset and WSearch service restarted.'
    }
}

Export-ModuleMember -Function @(
    'Invoke-SfcScan',
    'Invoke-DismRestoreHealth',
    'Invoke-WindowsUpdateReset',
    'Invoke-NetworkReset',
    'Invoke-StoreReset',
    'Invoke-PrintSpoolerFix',
    'Invoke-SearchIndexRebuild'
)
