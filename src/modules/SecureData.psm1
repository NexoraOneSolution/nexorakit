<#
.SYNOPSIS
    Secures %ProgramData%\NexoraKit so standard users cannot plant or tamper with
    files that NexoraKit later reads while elevated.
.DESCRIPTION
    - Owner = BUILTIN\Administrators; ACL = SYSTEM + Administrators Full, Users Read.
    - Inherited permissions are removed (protected ACL) and children are reset to inherit it.
    - Refuses to run if the folder or anything inside it is a junction/symlink.
    - Sensitive files (cloud-agent.json) get Admins + SYSTEM only.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

$script:SidAdmins = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
$script:SidSystem = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18')
$script:SidUsers  = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')

function Test-NexoraIsAdmin {
    [CmdletBinding()]
    param()
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-NexoraDataRoot {
    [CmdletBinding()]
    param()
    return (Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit')
}

function Assert-NoReparsePoint {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Refusing to use '$Path': it is a junction or symbolic link."
    }
    if ($item.PSIsContainer) {
        Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Refusing to use '$Path': '$($_.FullName)' is a junction or symbolic link."
            }
        }
    }
}

function New-NexoraDirectoryAcl {
    [CmdletBinding()]
    param([switch]$AdminsOnly)

    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($script:SidAdmins)
    $inherit = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
    $prop    = [System.Security.AccessControl.PropagationFlags]'None'
    foreach ($sid in @($script:SidAdmins, $script:SidSystem)) {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', $inherit, $prop, 'Allow')))
    }
    if (-not $AdminsOnly) {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($script:SidUsers, 'ReadAndExecute', $inherit, $prop, 'Allow')))
    }
    return $acl
}

function Initialize-NexoraDataDirectory {
    <#
    .SYNOPSIS
        Creates/hardens %ProgramData%\NexoraKit (and an optional sub folder) and returns its path.
        When not elevated, it only verifies there are no reparse points.
    #>
    [CmdletBinding()]
    param([string]$SubPath)

    $root = Get-NexoraDataRoot
    Assert-NoReparsePoint -Path $root

    if (Test-NexoraIsAdmin) {
        if (-not (Test-Path -LiteralPath $root)) {
            New-Item -ItemType Directory -Path $root -Force | Out-Null
        }
        Set-Acl -LiteralPath $root -AclObject (New-NexoraDirectoryAcl)
        # Children drop any explicit ACEs (e.g. planted by a standard user) and inherit the protected ACL.
        [void](Invoke-NativeTool icacls.exe @("$root\*", '/reset', '/T', '/C', '/Q'))
    }

    if ($SubPath) {
        $full = Join-Path -Path $root -ChildPath $SubPath
        Assert-NoReparsePoint -Path $full
        if (-not (Test-Path -LiteralPath $full)) {
            New-Item -ItemType Directory -Path $full -Force | Out-Null
        }
        return $full
    }
    return $root
}

function Protect-NexoraSecretFile {
    <#
    .SYNOPSIS
        Restricts a single file to Administrators + SYSTEM (no Users read).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    if (-not (Test-NexoraIsAdmin)) { return }
    $acl = New-Object System.Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($script:SidAdmins)
    foreach ($sid in @($script:SidAdmins, $script:SidSystem)) {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'Allow')))
    }
    Set-Acl -LiteralPath $Path -AclObject $acl
}

Export-ModuleMember -Function @(
    'Test-NexoraIsAdmin',
    'Get-NexoraDataRoot',
    'Assert-NoReparsePoint',
    'New-NexoraDirectoryAcl',
    'Initialize-NexoraDataDirectory',
    'Protect-NexoraSecretFile'
)
