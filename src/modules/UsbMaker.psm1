<#
.SYNOPSIS
    NexoraKit Windows Install USB Maker Module.
.DESCRIPTION
    Lists removable USB disks only (never system or fixed disks), requires
    typed disk-number confirmation, formats GPT + FAT32, copies Windows 10/11
    ISO contents, and splits install.wim with DISM when larger than 4 GB.
#>

function Get-RemovableUsbDisks {
    [CmdletBinding()]
    param()

    try {
        $disks = @(Get-Disk -ErrorAction Stop | Where-Object {
            $_.BusType -eq 'USB' -and -not $_.IsSystem -and -not $_.IsBoot -and $_.OperationalStatus -ne 'Offline'
        })
        $result = New-Object System.Collections.ArrayList
        foreach ($d in $disks) {
            [void]$result.Add([PSCustomObject]@{
                Number       = $d.Number
                FriendlyName = $d.FriendlyName
                SizeGB       = [math]::Round($d.Size / 1GB, 1)
                Partition    = $d.PartitionStyle
            })
        }
        return @($result)
    } catch {
        return @()
    }
}

function Open-MicrosoftIsoDownloadPage {
    [CmdletBinding()]
    param()
    Start-Process 'https://www.microsoft.com/software-download/windows11'
}

function New-WindowsInstallUsb {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$IsoPath,
        [Parameter(Mandatory = $true)][int]$DiskNumber,
        [Parameter(Mandatory = $true)][int]$ConfirmDiskNumber
    )

    if ($DiskNumber -ne $ConfirmDiskNumber) {
        return [PSCustomObject]@{ Success = $false; Message = 'Confirmation disk number did not match. Aborted without changes.' }
    }

    if (-not (Test-Path -LiteralPath $IsoPath -PathType Leaf) -or ($IsoPath -notmatch '\.iso$')) {
        return [PSCustomObject]@{ Success = $false; Message = "Valid .iso file not found: $IsoPath" }
    }

    $usbDisks = Get-RemovableUsbDisks
    $target = $usbDisks | Where-Object { $_.Number -eq $DiskNumber } | Select-Object -First 1
    if (-not $target) {
        return [PSCustomObject]@{ Success = $false; Message = "Disk $DiskNumber is not a valid removable USB disk. Operation blocked for safety." }
    }

    $mounted = $null
    try {
        # 1. Wipe, GPT, FAT32
        Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop
        Initialize-Disk -Number $DiskNumber -PartitionStyle GPT -ErrorAction Stop
        $part = New-Partition -DiskNumber $DiskNumber -UseMaximumSize -AssignDriveLetter -ErrorAction Stop
        $vol  = Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'NEXORA_WIN' -Confirm:$false -ErrorAction Stop
        $usbDrive = "$($vol.DriveLetter):"

        # 2. Mount ISO
        $mounted = Mount-DiskImage -ImagePath $IsoPath -PassThru -ErrorAction Stop
        $isoDriveLetter = ($mounted | Get-Volume).DriveLetter
        $isoRoot = "${isoDriveLetter}:"

        $wimPath = Join-Path -Path $isoRoot -ChildPath 'sources\install.wim'
        $needsSplit = $false
        if (Test-Path -LiteralPath $wimPath -PathType Leaf) {
            if ((Get-Item -LiteralPath $wimPath).Length -gt 4GB) {
                $needsSplit = $true
            }
        }

        if ($needsSplit) {
            & robocopy.exe "$isoRoot" "$usbDrive" /E /XF install.wim /R:1 /W:1 /NP /NFL /NDL | Out-Null
            $destSources = Join-Path -Path $usbDrive -ChildPath 'sources'
            if (-not (Test-Path -LiteralPath $destSources)) { New-Item -ItemType Directory -Path $destSources -Force | Out-Null }
            $swmOut = Join-Path -Path $destSources -ChildPath 'install.swm'
            & dism.exe /Split-Image /ImageFile:"$wimPath" /SWMFile:"$swmOut" /FileSize:3800 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "DISM /Split-Image failed with exit code $LASTEXITCODE" }
        } else {
            & robocopy.exe "$isoRoot" "$usbDrive" /E /R:1 /W:1 /NP /NFL /NDL | Out-Null
        }

        return [PSCustomObject]@{
            Success    = $true
            Drive      = $usbDrive
            SplitWim   = $needsSplit
            Message    = "Bootable Windows USB created on $usbDrive (Disk $DiskNumber, GPT/FAT32, SplitWim=$needsSplit)."
        }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "USB creation failed: $($_.Exception.Message)" }
    } finally {
        if ($mounted) {
            Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue
        }
    }
}

function New-UnattendedAnswerFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [string]$Language = 'en-US',
        [string]$TimeZone = 'UTC',
        [string]$LocalAccount = 'User',
        [string]$Preset = 'Office'
    )

    $langEsc = [System.Security.SecurityElement]::Escape($Language)
    $tzEsc   = [System.Security.SecurityElement]::Escape($TimeZone)
    $acctEsc = [System.Security.SecurityElement]::Escape($LocalAccount)
    $preEsc  = [System.Security.SecurityElement]::Escape($Preset)

    $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>$langEsc</InputLocale>
      <SystemLocale>$langEsc</SystemLocale>
      <UILanguage>$langEsc</UILanguage>
      <UserLocale>$langEsc</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <TimeZone>$tzEsc</TimeZone>
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <LocalAccounts>
          <LocalAccount wcm:action="add" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
            <Name>$acctEsc</Name>
            <Group>Administrators</Group>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
          <Order>1</Order>
          <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "&amp; ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Preset $preEsc -Silent"</CommandLine>
          <Description>Run NexoraKit Preset</Description>
        </SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
"@

    $parent = Split-Path -Parent $OutputPath
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $xml | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    return [PSCustomObject]@{ Success = $true; Path = $OutputPath }
}

Export-ModuleMember -Function @(
    'Get-RemovableUsbDisks',
    'Open-MicrosoftIsoDownloadPage',
    'New-WindowsInstallUsb',
    'New-UnattendedAnswerFile'
)
