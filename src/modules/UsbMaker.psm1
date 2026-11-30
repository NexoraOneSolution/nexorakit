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

function Save-OfficialIso {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$IsoId,
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [Parameter(Mandatory = $true)][string]$RootPath,
        [scriptblock]$OnProgress
    )

    $partialPath = $OutputPath + '.part'
    $createdPartial = $false
    try {
        if ($IsoId -notmatch '^[A-Za-z0-9._-]{1,80}$') { throw 'Invalid image identifier.' }
        if (-not [IO.Path]::IsPathRooted($OutputPath) -or $OutputPath -notmatch '^[A-Za-z]:\\') { throw 'Choose a local destination path.' }
        if ([IO.Path]::GetExtension($OutputPath) -notin @('.iso', '.img')) { throw 'The destination must end in .iso or .img.' }
        $catalogPath = Join-Path $RootPath 'catalog\isos.json'
        $entries = @(Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json)
        $entry = $entries | Where-Object { $_.id -ceq $IsoId } | Select-Object -First 1
        if (-not $entry -or -not $entry.downloadUrl -or -not $entry.downloadSha256 -or -not $entry.officialDomain) {
            throw 'This image does not have a verified direct download. Open its official download page instead.'
        }
        if ($entry.downloadSha256 -notmatch '^[A-Fa-f0-9]{64}$') { throw 'The catalog checksum is invalid.' }
        $uri = [Uri]$entry.downloadUrl
        if ($uri.Scheme -ne 'https' -or $uri.Host -notmatch ('(^|\.)' + [regex]::Escape([string]$entry.officialDomain) + '$')) {
            throw 'The catalog download URL is not on the publisher domain.'
        }
        if ([IO.Path]::GetFileName($uri.AbsolutePath) -notmatch '\.(iso|img)$') { throw 'The publisher URL is not a supported disk image.' }
        if (Test-Path -LiteralPath $OutputPath) { throw 'The selected destination already exists. Choose another filename.' }
        $parent = Split-Path -Parent $OutputPath
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw 'The selected destination folder does not exist.' }

        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $response = $null
        for ($redirect = 0; $redirect -le 5; $redirect++) {
            $request = [Net.HttpWebRequest]::Create($uri)
            $request.Method = 'GET'
            $request.AllowAutoRedirect = $false
            $request.UserAgent = 'NexoraOne-Kit'
            try { $response = [Net.HttpWebResponse]$request.GetResponse() }
            catch [Net.WebException] {
                if ($_.Exception.Response) { $response = [Net.HttpWebResponse]$_.Exception.Response } else { throw }
            }
            $code = [int]$response.StatusCode
            if ($code -ge 300 -and $code -lt 400) {
                $location = $response.Headers['Location']
                $response.Close()
                if (-not $location -or $redirect -eq 5) { throw 'The publisher download redirected too many times.' }
                $next = [Uri]::new($uri, $location)
                if ($next.Scheme -ne 'https' -or $next.Host -notmatch ('(^|\.)' + [regex]::Escape([string]$entry.officialDomain) + '$')) {
                    throw 'The publisher redirected outside its official domain; download cancelled.'
                }
                $uri = $next
                $response = $null
                continue
            }
            if ($code -ne 200) { $response.Close(); throw "Publisher returned HTTP $code." }
            break
        }
        if (-not $response) { throw 'Could not connect to the official download.' }
        $inputStream = $response.GetResponseStream()
        $outputStream = [IO.File]::Open($partialPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $createdPartial = $true
        try {
            $buffer = New-Object byte[] 1048576
            $received = [long]0
            $total = [long]$response.ContentLength
            while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $outputStream.Write($buffer, 0, $read)
                $received += $read
                if ($OnProgress -and $total -gt 0) { & $OnProgress ([int][math]::Min(95, [math]::Floor(($received * 95) / $total))) $received $total }
            }
        } finally {
            $outputStream.Dispose()
            $inputStream.Dispose()
            $response.Close()
        }
        if ($total -gt 0 -and $received -ne $total) { throw 'The download ended before the publisher file was complete.' }
        if ($OnProgress) { & $OnProgress 96 $received $total }
        $actualHash = (Get-FileHash -LiteralPath $partialPath -Algorithm SHA256).Hash
        if ($actualHash -ine $entry.downloadSha256) { throw 'SHA-256 verification failed. The downloaded image was deleted.' }
        [IO.File]::Move($partialPath, $OutputPath)
        $createdPartial = $false
        if ($OnProgress) { & $OnProgress 100 $received $total }
        return [PSCustomObject]@{ Success = $true; Path = $OutputPath; Sha256 = $actualHash; Message = 'Download complete. SHA-256 matches the publisher checksum.' }
    } catch {
        if ($createdPartial -and (Test-Path -LiteralPath $partialPath)) { Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue }
        return [PSCustomObject]@{ Success = $false; Path = $null; Sha256 = $null; Message = $_.Exception.Message }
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

# ---------------------------------------------------------------------------
# Raw image writing (Linux / rescue ISOs and .img files), issue #20
# ---------------------------------------------------------------------------

$script:RawBlockSize = 4MB
$script:RawPadTo = 4096   # pad the last block to a whole 4 KiB sector

function Copy-ImageToStream {
    <#
    .SYNOPSIS
        Copies an image file to a writable stream in sector-aligned blocks.
        Returns the image length and its SHA-256 (computed while copying).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ImagePath,
        [Parameter(Mandatory = $true)][System.IO.Stream]$Target,
        [scriptblock]$OnProgress,
        [int]$BlockSize = $script:RawBlockSize
    )

    $sha = [System.Security.Cryptography.SHA256]::Create()
    $src = [System.IO.File]::OpenRead($ImagePath)
    try {
        $total = $src.Length
        $buffer = New-Object byte[] $BlockSize
        $done = [long]0
        $lastPct = -1
        while ($true) {
            $read = 0
            while ($read -lt $BlockSize) {
                $n = $src.Read($buffer, $read, $BlockSize - $read)
                if ($n -le 0) { break }
                $read += $n
            }
            if ($read -le 0) { break }
            [void]$sha.TransformBlock($buffer, 0, $read, $null, 0)
            $writeLen = $read
            if ($read % $script:RawPadTo -ne 0) {
                $writeLen = [int]([math]::Ceiling($read / $script:RawPadTo) * $script:RawPadTo)
                [Array]::Clear($buffer, $read, $writeLen - $read)
            }
            $Target.Write($buffer, 0, $writeLen)
            $done += $read
            $pct = if ($total -gt 0) { [int][math]::Floor($done * 100 / $total) } else { 100 }
            if ($OnProgress -and $pct -ge $lastPct + 2) { & $OnProgress $pct 'write'; $lastPct = $pct }
            if ($read -lt $BlockSize) { break }
        }
        $Target.Flush()
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        return [PSCustomObject]@{ Length = $total; Sha256 = ([BitConverter]::ToString($sha.Hash) -replace '-', '') }
    } finally {
        $src.Dispose()
        $sha.Dispose()
    }
}

function Get-StreamSha256 {
    <#
    .SYNOPSIS
        SHA-256 of the first Length bytes of a readable stream (used to verify what was written).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][System.IO.Stream]$Source,
        [Parameter(Mandatory = $true)][long]$Length,
        [scriptblock]$OnProgress,
        [int]$BlockSize = $script:RawBlockSize
    )

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $buffer = New-Object byte[] $BlockSize
        $left = $Length
        $lastPct = -1
        while ($left -gt 0) {
            # Read whole aligned blocks from the device, hash only the image's bytes.
            $want = [int][math]::Min($BlockSize, [math]::Ceiling($left / $script:RawPadTo) * $script:RawPadTo)
            $read = 0
            while ($read -lt $want) {
                $n = $Source.Read($buffer, $read, $want - $read)
                if ($n -le 0) { break }
                $read += $n
            }
            if ($read -le 0) { throw 'The drive returned less data than was written.' }
            $use = [int][math]::Min($read, $left)
            [void]$sha.TransformBlock($buffer, 0, $use, $null, 0)
            $left -= $use
            $pct = [int][math]::Floor(($Length - $left) * 100 / $Length)
            if ($OnProgress -and $pct -ge $lastPct + 2) { & $OnProgress $pct 'verify'; $lastPct = $pct }
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        return ([BitConverter]::ToString($sha.Hash) -replace '-', '')
    } finally {
        $sha.Dispose()
    }
}

function Open-PhysicalDiskStream {
    <#
    .SYNOPSIS
        Opens \\.\PhysicalDriveN as a stream (.NET Framework's FileStream refuses device paths).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$DiskNumber,
        [switch]$Write
    )

    if (-not ('NexoraKit.RawDisk' -as [type])) {
        Add-Type -Namespace NexoraKit -Name RawDisk -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFile(string name, uint access, uint share, System.IntPtr security, uint disposition, uint flags, System.IntPtr template);
'@
    }
    $GENERIC_READ = [uint32]2147483648; $GENERIC_WRITE = [uint32]1073741824
    $access = if ($Write) { $GENERIC_READ -bor $GENERIC_WRITE } else { $GENERIC_READ }
    $flags = if ($Write) { [uint32]2147483648 } else { [uint32]0 }   # FILE_FLAG_WRITE_THROUGH
    $handle = [NexoraKit.RawDisk]::CreateFile("\\.\PhysicalDrive$DiskNumber", $access, 3, [IntPtr]::Zero, 3, $flags, [IntPtr]::Zero)
    if ($handle.IsInvalid) {
        $err = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Could not open disk $DiskNumber (Windows error $err). Run NexoraOne Kit as administrator and close programs using the drive."
    }
    $mode = if ($Write) { [System.IO.FileAccess]::ReadWrite } else { [System.IO.FileAccess]::Read }
    return New-Object System.IO.FileStream($handle, $mode, 4096, $false)
}

function Write-RawImageToUsb {
    <#
    .SYNOPSIS
        Writes an .iso/.img byte-for-byte to a removable USB disk and verifies it with SHA-256.
        Only removable USB disks are accepted, and the typed confirmation must match.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ImagePath,
        [Parameter(Mandatory = $true)][int]$DiskNumber,
        [Parameter(Mandatory = $true)][int]$ConfirmDiskNumber,
        [scriptblock]$OnProgress
    )

    if ($DiskNumber -ne $ConfirmDiskNumber) {
        return [PSCustomObject]@{ Success = $false; Message = 'Confirmation disk number did not match. Aborted without changes.' }
    }
    if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf) -or ($ImagePath -notmatch '\.(iso|img)$')) {
        return [PSCustomObject]@{ Success = $false; Message = "Valid .iso or .img file not found: $ImagePath" }
    }
    $target = @(Get-RemovableUsbDisks) | Where-Object { $_.Number -eq $DiskNumber } | Select-Object -First 1
    if (-not $target) {
        return [PSCustomObject]@{ Success = $false; Message = "Disk $DiskNumber is not a removable USB disk. Operation blocked for safety." }
    }
    $disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
    $imageLength = (Get-Item -LiteralPath $ImagePath).Length
    if ($imageLength -gt $disk.Size) {
        return [PSCustomObject]@{ Success = $false; Message = ("The image ({0:N1} GB) is larger than the USB drive ({1:N1} GB)." -f ($imageLength / 1GB), ($disk.Size / 1GB)) }
    }

    $wentOffline = $false
    try {
        # Remove partitions so no mounted volume locks the drive, then keep Windows from re-mounting it mid-write.
        try { Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop } catch { Write-Verbose "Clear-Disk: $($_.Exception.Message)" }
        Set-Disk -Number $DiskNumber -IsOffline $true -ErrorAction Stop
        $wentOffline = $true

        $out = Open-PhysicalDiskStream -DiskNumber $DiskNumber -Write
        try { $written = Copy-ImageToStream -ImagePath $ImagePath -Target $out -OnProgress $OnProgress }
        finally { $out.Dispose() }

        $in = Open-PhysicalDiskStream -DiskNumber $DiskNumber
        try { $check = Get-StreamSha256 -Source $in -Length $written.Length -OnProgress $OnProgress }
        finally { $in.Dispose() }

        if ($check -ne $written.Sha256) {
            return [PSCustomObject]@{ Success = $false; Sha256 = $written.Sha256; Message = 'Verification FAILED: the data read back from the USB drive does not match the image. The drive may be faulty; do not boot from it.' }
        }
        return [PSCustomObject]@{ Success = $true; Sha256 = $written.Sha256; Message = ("Image written to disk {0} ({1}) and verified (SHA-256 {2})." -f $DiskNumber, $target.FriendlyName, $written.Sha256.Substring(0, 16)) }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "Writing the image failed: $($_.Exception.Message)" }
    } finally {
        if ($wentOffline) {
            try { Set-Disk -Number $DiskNumber -IsOffline $false -ErrorAction SilentlyContinue; Update-Disk -Number $DiskNumber -ErrorAction SilentlyContinue } catch { Write-Verbose 'Disk rescan skipped' }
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
    'Save-OfficialIso',
    'Open-MicrosoftIsoDownloadPage',
    'New-WindowsInstallUsb',
    'Copy-ImageToStream',
    'Get-StreamSha256',
    'Open-PhysicalDiskStream',
    'Write-RawImageToUsb',
    'New-UnattendedAnswerFile'
)
