$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\CloudAgent.psm1') -Force

Describe 'CloudAgent Module (Opt-In Only)' {
    It 'Is disabled by default when no cloud-agent.json exists' {
        $tmpCfg = Join-Path $env:TEMP ("nexora-cloud-none-{0}.json" -f ([guid]::NewGuid().ToString('N')))
        $status = Get-CloudEnrollmentStatus -ConfigPath $tmpCfg
        $status.Enabled | Should Be $false
        $status.Managed | Should Be $false
    }

    It 'Enforces strict action allowlist and blocks arbitrary shell commands' {
        Test-CloudActionAllowed -Action 'install-preset' | Should Be $true
        Test-CloudActionAllowed -Action 'cleanup' | Should Be $true
        Test-CloudActionAllowed -Action 'repair' | Should Be $true
        Test-CloudActionAllowed -Action 'powershell -enc ...' | Should Be $false
        Test-CloudActionAllowed -Action 'cmd /c whoami' | Should Be $false
    }

    It 'Verifies HMAC-SHA256 command signatures and rejects tampered or disallowed commands' {
        $secret = 'super-secret-device-key'
        $sig = Get-CommandHmacSignature -CommandId 'cmd-1' -Action 'cleanup' -Arg '' -DeviceSecret $secret
        $validCmd = [PSCustomObject]@{ id = 'cmd-1'; action = 'cleanup'; arg = ''; signature = $sig }
        Test-CloudCommandSignature -CommandObj $validCmd -DeviceSecret $secret | Should Be $true

        $tampered = [PSCustomObject]@{ id = 'cmd-1'; action = 'repair'; arg = ''; signature = $sig }
        Test-CloudCommandSignature -CommandObj $tampered -DeviceSecret $secret | Should Be $false
    }
}
