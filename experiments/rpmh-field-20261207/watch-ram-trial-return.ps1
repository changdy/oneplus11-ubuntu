param(
    [Parameter(Mandatory)][string]$TrialBuild,
    [Parameter(Mandatory)][string]$Record,
    [switch]$Ipv4,
    [switch]$TrialObserved,
    [string]$PreviousBootId,
    [int]$Minutes = 6
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'classify-ram-return.ps1')
$knownHosts = (Resolve-Path -LiteralPath 'build/userdata-install-20261205/ready-c/usb-known-hosts').Path
$identity = (Resolve-Path -LiteralPath 'build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519').Path
$family = if ($Ipv4) { '-4' } else { '-6' }
function Get-SalamiUsbPeer {
    if ($env:SALAMI_USB_IPV6 -notmatch '^fe80:[0-9a-f:]+%[0-9]+$') {
        throw 'Set SALAMI_USB_IPV6 to the paired USB link-local address with interface index.'
    }
    return "salami@$env:SALAMI_USB_IPV6"
}
$address = if ($Ipv4) { 'salami@192.168.77.2' } else { (Get-SalamiUsbPeer) }
$bootIdPattern='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
if ($PreviousBootId -and $PreviousBootId -cnotmatch $bootIdPattern) { throw 'Invalid boot ID for the installed system' }
$probe='cat /proc/uptime; uname -r; findmnt -rn -o SOURCE,FSTYPE /; test ! -r /run/salami-userdata-trial/boot-id || cat /run/salami-userdata-trial/boot-id'
if ($PreviousBootId) { $probe+='; cat /proc/sys/kernel/random/boot_id' }
$arguments = @($family, '-o', 'HostKeyAlias=192.168.77.2', '-o', 'BatchMode=yes',
    '-o', 'ConnectTimeout=3', '-o', 'IdentitiesOnly=yes', '-o', 'StrictHostKeyChecking=yes',
    '-o', "UserKnownHostsFile=$knownHosts", '-i', $identity, $address,
    $probe)
$startInfo = [Diagnostics.ProcessStartInfo]::new((Get-Command 'ssh.exe').Source)
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $true
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $true
foreach ($argument in $arguments) { $startInfo.ArgumentList.Add($argument) }

$started = Get-Date
$deadline = $started.AddMinutes($Minutes)
Get-Date -Format o | Set-Content -LiteralPath $Record
$sawTrial = [bool]$TrialObserved
do {
    $process = [Diagnostics.Process]::Start($startInfo)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(7000)) {
            try { $process.Kill() } catch [InvalidOperationException] { }
            $process.WaitForExit()
            $result = 'SSH did not respond in 7s'
        } elseif ($process.ExitCode -eq 0) {
            $lines = @($stdout.GetAwaiter().GetResult() -split '\r?\n' | Where-Object { $_ })
            $result = 'SSH: ' + (($lines | Where-Object { $_ -cnotmatch $bootIdPattern }) -join ' | ')
            $sawTrial = $sawTrial -or ($lines -contains $TrialBuild)
            $returnState=Get-SalamiReturnState $lines $sawTrial $PreviousBootId
            if ($returnState -eq 'trial-return') {
                (Get-Date -Format o) + ' Observed trial and installed Ubuntu return. ' + $result | Tee-Object -Append -FilePath $Record
                exit 0
            }
            if ($returnState -eq 'stock-only') {
                (Get-Date -Format o) + ' New installed Ubuntu boot. Trial userspace and reset cause unconfirmed. ' + $result | Tee-Object -Append -FilePath $Record
                exit 3
            }
        } else {
            $detail = $stderr.GetAwaiter().GetResult().Trim() -replace '\r?\n', ' | '
            $result = 'SSH exit=' + $process.ExitCode + ' ' + $detail
        }
        (Get-Date -Format o) + ' ' + $result | Tee-Object -Append -FilePath $Record
    } finally {
        $process.Dispose()
    }
    Start-Sleep -Seconds 5
} while ((Get-Date) -lt $deadline)
exit 2
