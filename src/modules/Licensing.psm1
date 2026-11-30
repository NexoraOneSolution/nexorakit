<#
.SYNOPSIS
    NexoraKit Official Windows & Office Licensing Module.
.DESCRIPTION
    Read-only activation status checks, user-supplied product key entry
    (slmgr /ipk), and links to official Microsoft activation & purchase pages.
    Contains NO unofficial activation, KMS, HWID, or license-bypass tools.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Test-ProductKeyFormat {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProductKey
    )

    return ($ProductKey.Trim() -match '^[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}$')
}

function Get-WindowsLicenseStatus {
    [CmdletBinding()]
    param()

    $statusText = 'Unknown'
    $partialKey = ''
    $description = 'Windows'

    try {
        $lic = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction Stop | Select-Object -First 1
        if ($lic) {
            $description = $lic.Name
            $partialKey  = $lic.PartialProductKey
            $statusText  = switch ([int]$lic.LicenseStatus) {
                0 { 'Unlicensed'; break }
                1 { 'Licensed (Activated)'; break }
                2 { 'OOB Grace'; break }
                3 { 'OOT Grace'; break }
                4 { 'Non-Genuine Grace'; break }
                5 { 'Notification'; break }
                6 { 'Extended Grace'; break }
                default { "Status $($lic.LicenseStatus)" }
            }
        }
    } catch {
        # Fallback to slmgr
    }

    $slmgrDli = ''
    try {
        $slmgrPath = Join-Path $env:SystemRoot 'System32\slmgr.vbs'
        if (Test-Path -LiteralPath $slmgrPath) {
            $slmgrDli = ((Invoke-NativeTool cscript.exe @('//nologo', $slmgrPath, '/dli')).Output -join "`n").Trim()
        }
    } catch {
        $slmgrDli = ''
    }

    return [PSCustomObject]@{
        Product     = $description
        Status      = $statusText
        PartialKey  = $partialKey
        Details     = $slmgrDli
    }
}

function Get-OfficeLicenseStatus {
    [CmdletBinding()]
    param()

    $candidates = @(
        "$env:ProgramFiles\Microsoft Office\Office16\ospp.vbs",
        "${env:ProgramFiles(x86)}\Microsoft Office\Office16\ospp.vbs",
        "$env:ProgramFiles\Microsoft Office\Office15\ospp.vbs"
    )
    $ospp = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $ospp) {
        return [PSCustomObject]@{ Installed = $false; Details = 'Microsoft Office (MSI/C2R ospp.vbs) not detected.' }
    }

    $out = (Invoke-NativeTool cscript.exe @('//nologo', $ospp, '/dstatus')).Output -join "`n"
    return [PSCustomObject]@{ Installed = $true; Details = $out.Trim() }
}

function Set-WindowsProductKey {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProductKey
    )

    if (-not (Test-ProductKeyFormat -ProductKey $ProductKey)) {
        return [PSCustomObject]@{ Success = $false; Message = 'Invalid product key format. Expected XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.' }
    }

    $slmgrPath = Join-Path $env:SystemRoot 'System32\slmgr.vbs'
    $ipk = Invoke-NativeTool cscript.exe @('//nologo', $slmgrPath, '/ipk', $ProductKey.Trim()); $out = (@($ipk.Output) + @($ipk.Errors)) -join "`n"
    return [PSCustomObject]@{
        Success = ($LASTEXITCODE -eq 0)
        Message = if ($out) { $out.Trim() } else { "slmgr /ipk exited with code $LASTEXITCODE" }
    }
}

function Open-ActivationSettings {
    [CmdletBinding()]
    param()
    Start-Process 'ms-settings:activation'
}

function Open-MicrosoftPurchasePage {
    [CmdletBinding()]
    param()
    Start-Process 'https://www.microsoft.com/en-us/windows/get-windows-11'
}

Export-ModuleMember -Function @(
    'Test-ProductKeyFormat',
    'Get-WindowsLicenseStatus',
    'Get-OfficeLicenseStatus',
    'Set-WindowsProductKey',
    'Open-ActivationSettings',
    'Open-MicrosoftPurchasePage'
)
