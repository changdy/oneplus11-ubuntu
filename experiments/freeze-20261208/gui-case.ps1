param([Security.SecureString]$Credential,[ValidateSet('rpmh-ram-20261207T145241Z','rpmh-ram-20261208T000026Z','rpmh-ram-20261208T061403Z','rpmh-ram-20261208T111301Z','rpmh-ram-20261208T114828Z','rpmh-ram-20261208T122534Z','rpmh-ram-20261208T125011Z','rpmh-ram-20261208T133839Z','stock')][string]$Build,[switch]$Ipv6,[switch]$DisplayOnly)
$ErrorActionPreference='Stop'
$project=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$known=Join-Path $project 'build/userdata-install-20261205/ready-c/usb-known-hosts'
$identity=Join-Path $project 'build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519'
$options=@('-4','-o','BatchMode=yes','-o','HostKeyAlias=192.168.77.2','-o','ConnectTimeout=3','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=yes','-o',"UserKnownHostsFile=$known",'-i',$identity)
$target='salami@192.168.77.2'
function Get-SalamiUsbPeer {
    if ($env:SALAMI_USB_IPV6 -notmatch '^fe80:[0-9a-f:]+%[0-9]+$') {
        throw 'Set SALAMI_USB_IPV6 to the paired USB link-local address with interface index.'
    }
    return "salami@$env:SALAMI_USB_IPV6"
}
if ($Ipv6) { $options[0]='-6'; $target=(Get-SalamiUsbPeer) }
if ($null -eq $Credential) { $Credential=Read-Host 'Phone login (private input)' -AsSecureString }
$begin=[DateTimeOffset]::Now
do {
    $probe='test "$(cat /run/salami-userdata-trial/boot-id 2>/dev/null)" = __ID__ && test "$(findmnt -nro FSTYPE /dev/shm)" = tmpfs && pgrep -x phrog >/dev/null && mktemp -d /dev/shm/salami-mm0-gui.XXXXXXXX'
    if ($Build -eq 'stock') {
        $probe='test "$(cat /etc/salami-userdata-build)" = phb110-ubuntu-userdata-20261205T050700Z && test "$(findmnt -nro SOURCE,FSTYPE /)" = "/dev/sda14 ext4" && test "$(cat /sys/bus/platform/drivers/msm-mdss/ae00000.display-subsystem/power/control)" = on && test "$(findmnt -nro FSTYPE /dev/shm)" = tmpfs && mktemp -d /dev/shm/salami-mm0-gui.XXXXXXXX'
    }
    $stage=& ssh.exe @options $target $probe.Replace('__ID__',$Build) 2>$null
    if ($LASTEXITCODE -eq 0 -and $stage -cmatch '^/dev/shm/salami-mm0-gui\.[A-Za-z0-9]{8}$') { break }
    Start-Sleep -Seconds 1
} while (([DateTimeOffset]::Now-$begin).TotalSeconds -lt 145)
if ([string]::IsNullOrWhiteSpace($stage)) { throw 'Verified MM0 greeter not observed' }
$prefix='gui-'+(Get-Date -Format 'HHmmss')
$outlog=Join-Path $PSScriptRoot "$prefix.txt"
$binaries=@((Join-Path $PSScriptRoot 'gui-tools/grim'))
if (-not $DisplayOnly) { $binaries+=(Join-Path $PSScriptRoot 'gui-tools/wtype') }
& scp.exe -q @options @binaries "${target}:${stage}/"
if ($LASTEXITCODE -ne 0) { throw 'Could not stage verified GUI tools in RAM' }
$script=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'gui-probe.py')).Replace("`r`n","`n").Replace('rpmh-ram-20261208T000026Z',$Build)
$code=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script))
function Invoke-Phrog([string]$action) {
    $psi=[Diagnostics.ProcessStartInfo]::new((Get-Command ssh.exe).Source)
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.RedirectStandardInput=$true
    $psi.RedirectStandardOutput=$true
    $psi.RedirectStandardError=$true
    $request="sudo -S -p '' /usr/bin/python3 -c `"import base64;exec(base64.b64decode('$code'))`" '$stage' '$action' '$Build'"
    foreach ($arg in ($options + @('-T',$target,$request))) { $psi.ArgumentList.Add($arg) }
    $p=[Diagnostics.Process]::Start($psi)
    try {
        $p.StandardInput.WriteLine([Net.NetworkCredential]::new('', $Credential).Password)
        if ($action -eq 'login') { $p.StandardInput.WriteLine([Net.NetworkCredential]::new('', $Credential).Password) }
        $p.StandardInput.Close()
        $stdout=$p.StandardOutput.ReadToEndAsync()
        $stderr=$p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(43000)) { $p.Kill(); throw 'GUI validation timed out' }
        $stdout.GetAwaiter().GetResult() | Add-Content -LiteralPath $outlog
        $stderr.GetAwaiter().GetResult() | Add-Content -LiteralPath $outlog
        return $p.ExitCode
    } finally { $p.Dispose() }
}
$action=if ($DisplayOnly) { 'capture-only' } else { 'capture' }
if ((Invoke-Phrog $action) -ne 0 -or -not (Select-String -LiteralPath $outlog -Quiet -SimpleMatch 'Greeter capture ready.')) {
    if ($DisplayOnly) { throw "The greeter capture did not complete. See $outlog" }
    return
}
& scp.exe -q @options "${target}:/run/salami-mm0-gui/greeter.png" (Join-Path $PSScriptRoot "$prefix-greeter.png")
if ($LASTEXITCODE -ne 0) { throw 'Greeter screenshot unavailable' }
if ($DisplayOnly) {
    Write-Output "Saved $prefix-greeter.png from $Build"
    if ($Build -eq 'stock') { return }
    # A freshly started greeter can still show its spinner in the first frame.
    # Keep the second capture passive and earlier than its ordinary idle timeout.
    Start-Sleep -Seconds 24
    $offset=[IO.File]::ReadAllText($outlog).Length
    $lateExit=Invoke-Phrog 'capture-only'
    $newOutput=[IO.File]::ReadAllText($outlog).Substring($offset)
    if ($lateExit -eq 0 -and $newOutput.Contains('Greeter capture ready.')) {
        & scp.exe -q @options "${target}:/run/salami-mm0-gui/greeter.png" (Join-Path $PSScriptRoot "$prefix-later.png")
        if ($LASTEXITCODE -eq 0) { Write-Output "Saved $prefix-later.png from $Build at $(Get-Date -Format o)" }
    }
    return
}
$gate=Join-Path $PSScriptRoot "$prefix-enter"
$until=[DateTimeOffset]::Now.AddSeconds(70)
while ((-not (Test-Path -LiteralPath $gate)) -and [DateTimeOffset]::Now -lt $until) { Start-Sleep -Milliseconds 500 }
if ((Test-Path -LiteralPath $gate) -and (Get-Content -LiteralPath $gate -Raw).Trim() -ceq 'phrog-pin-page') { $null=Invoke-Phrog login }
