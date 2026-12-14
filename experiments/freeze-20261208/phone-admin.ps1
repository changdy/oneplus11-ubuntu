param([Parameter(Mandatory)][ValidateSet('survey','trial','history','return','prepare','screen','stockhold','stocksnapshot','stockrescue','orderly','panelbase','panellive')][string]$Mode,
    [ValidateSet('bounded','off','mm0','hold','driver')][string]$Variant='bounded',
    [Security.SecureString]$Credential,[switch]$Ipv6,[switch]$LongIdle,[switch]$RenderTrial,[switch]$Reset8Min,[switch]$ObservePanel,[switch]$IccErrors,[switch]$PanelReadback,[switch]$PanelFhd)
$ErrorActionPreference='Stop'
if ($PanelFhd) { $PanelReadback=$true }
$project=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$known=Join-Path $project 'build/userdata-install-20261205/ready-c/usb-known-hosts'
$identity=Join-Path $project 'build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519'
$ids=@{ bounded='rpmh-ram-20261207T145241Z'; hold='rpmh-ram-20261207T145241Z'; off='rpmh-ram-20261207T235602Z'; mm0='rpmh-ram-20261208T000026Z'; driver='rpmh-ram-20261208T015006Z' }
$body=[IO.File]::ReadAllText((Join-Path $PSScriptRoot "$Mode.sh")).Replace("`r`n","`n")
if ($Mode -in 'panelbase','panellive') {
    $panelState=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'panel-state.sh')).Replace("`r`n","`n")
    $body=$body.Replace('__PANEL_STATE__',$panelState)
}
if ($Mode -eq 'panellive' -or $ObservePanel) {
    $panelEvents=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'panel-events.sh')).Replace("`r`n","`n")
    $body=$body.Replace('__PANEL_EVENTS__',$panelEvents)
}
if ($IccErrors -and -not $Reset8Min) { throw 'The ICC error candidate requires the protected trial' }
if ($PanelReadback -and (-not $ObservePanel -or -not $Reset8Min -or $Mode -ne 'trial')) { throw 'Use panel readback only during a protected panel observation' }
if ($Reset8Min) {
    if ($Variant -ne 'driver') { throw 'Eight-minute reset requires the MDSS driver trial' }
    $ids.driver=(& (Join-Path $PSScriptRoot 'get-protected-profile.ps1') -IccErrors:$IccErrors -PanelReadback:$PanelReadback -PanelFhd:$PanelFhd).Build
}
if ($Mode -eq 'stockhold') {
    $helper=[IO.File]::ReadAllText((Join-Path $project 'scripts/set-mdss-runtime-pm.sh')).Replace("`r`n","`n")
    $body=$body.Replace('__SET_MDSS_RUNTIME_PM__',$helper)
}
if ($Mode -eq 'trial') {
    $relay=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'stream.py')).Replace("`r`n","`n")
    $relay64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($relay))
    $stackObserver=[IO.File]::ReadAllText((Join-Path $project 'scripts/report-salami-blocked-tasks.sh')).Replace("`r`n","`n")
    $body=$body.Replace('__KMSG_RELAY_BASE64__',$relay64).Replace('__FIELD_STACK_OBSERVER__',$stackObserver)
    $guard=if ($Reset8Min) { 'test -d /sys/module/salami_trial_reset || { echo "Eight-minute kernel reset is not armed"; exit 1; }' } else { ':' }
    $captureSeconds=if ($Reset8Min) { '570' } else { '330' }
    $body=$body.Replace('__RESET_GUARD__',$guard).Replace('__RELAY_SECONDS__',$captureSeconds)
    $schedule='short'
    $longObserver=''
    $panelObserver=''
    $panelRead=''
    if ($PanelReadback) {
        $irqSource=[IO.File]::ReadAllText((Join-Path $project 'scripts/report-salami-display-irqs.py')).Replace("`r`n","`n")
        $panelRead=[IO.File]::ReadAllText((Join-Path $project 'build/panel-readback-20261208/field-read.sh')).Replace("`r`n","`n")
        $panelRead="python3 -u - <<'SALAMI_DPU_IRQS' &`n" + $irqSource + "`nSALAMI_DPU_IRQS`n" + $panelRead
    }
    $body=$body.Replace('__FIELD_DCS_READ__',$panelRead)
    if ($ObservePanel) {
        if ($Variant -ne 'driver' -or -not $Reset8Min -or $LongIdle) { throw 'Panel observation requires the protected driver trial without long blanking' }
        $schedule='panel'
        $panelObserver=$panelEvents + "`n" + [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'panel-state.sh')).Replace("`r`n","`n") + "`n" +
            [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'observe-panel.sh')).Replace("`r`n","`n")
    }
    if ($LongIdle) {
        if ($Variant -ne 'driver') { throw 'Long blank requires the driver RAM trial' }
        $schedule='long'
        $longObserver=[IO.File]::ReadAllText((Join-Path $project 'build/freeze-mdss-20261208/field-long-blank.sh')).Replace("`r`n","`n")
    }
    $body=$body.Replace($ids.bounded,$ids[$Variant]).Replace('__MODE__',$Variant).Replace('__SCHEDULE__',$schedule).Replace('__FIELD_LONG_BLANK__',$longObserver).Replace('__FIELD_PANEL__',$panelObserver)
}
if ($RenderTrial) {
    if ($Mode -ne 'trial') { throw 'Only a RAM trial observer can be rendered' }
    Write-Output $body
    return
}
$encoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($body))
$secret=$Credential
if ($null -eq $secret) { $secret=Read-Host 'Phone sudo (private input)' -AsSecureString }
$start=[Diagnostics.ProcessStartInfo]::new((Get-Command ssh.exe).Source)
$start.UseShellExecute=$false
$start.CreateNoWindow=$true
$start.RedirectStandardInput=$true
$start.RedirectStandardOutput=$true
$start.RedirectStandardError=$true
$options=@('-4','-T','-o','BatchMode=yes','-o','HostKeyAlias=192.168.77.2','-o','ConnectTimeout=3','-o','StrictHostKeyChecking=yes','-o','IdentitiesOnly=yes','-o',"UserKnownHostsFile=$known",'-i',$identity,'salami@192.168.77.2')
function Get-SalamiUsbPeer {
    if ($env:SALAMI_USB_IPV6 -notmatch '^fe80:[0-9a-f:]+%[0-9]+$') {
        throw 'Set SALAMI_USB_IPV6 to the paired USB link-local address with interface index.'
    }
    return "salami@$env:SALAMI_USB_IPV6"
}
if ($Ipv6) { $options[0]='-6'; $options[-1]=(Get-SalamiUsbPeer) }
if ($Mode -eq 'trial') {
    $until=[DateTimeOffset]::Now.AddMinutes(5)
    $observerDeadline=[DateTimeOffset]::Now.AddMinutes(10)
    function Get-TrialMarker([string[]]$SshArguments) {
        $info=[Diagnostics.ProcessStartInfo]::new($start.FileName)
        $info.UseShellExecute=$false; $info.CreateNoWindow=$true
        $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
        foreach ($item in $SshArguments) { $info.ArgumentList.Add($item) }
        $info.ArgumentList.Add('cat /run/salami-userdata-trial/boot-id 2>/dev/null')
        $probe=[Diagnostics.Process]::Start($info)
        try {
            $output=$probe.StandardOutput.ReadToEndAsync()
            $errText=$probe.StandardError.ReadToEndAsync()
            if (-not $probe.WaitForExit(6500)) {
                try { $probe.Kill() } catch [InvalidOperationException] { }
                $probe.WaitForExit()
                return
            }
            if ($probe.ExitCode -eq 0) { $output.GetAwaiter().GetResult().Trim() }
        } finally { $probe.Dispose() }
    }
    $v6=$options.Clone()
    $v6[0]='-6'; $v6[-1]=(Get-SalamiUsbPeer)
    do {
        $active=Get-TrialMarker $options
        if ($active -ceq $ids[$Variant]) { break }
        $active=Get-TrialMarker $v6
        if ($active -ceq $ids[$Variant]) { $options=$v6; break }
        Start-Sleep -Milliseconds 700
    } while ([DateTimeOffset]::Now -lt $until)
    if ($active -cne $ids[$Variant]) { throw 'Expected RAM kernel was not detected' }
}
$remoteCommand=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'field-stdin.sh')).Replace("`r`n","`n")
foreach ($arg in (@('-o','ServerAliveInterval=5','-o','ServerAliveCountMax=2') + $options + @($remoteCommand))) { $start.ArgumentList.Add($arg) }
$p=[Diagnostics.Process]::Start($start)
try {
    $p.StandardInput.NewLine="`n"
    $p.StandardInput.WriteLine($encoded)
    $p.StandardInput.WriteLine([Net.NetworkCredential]::new('', $secret).Password)
    $p.StandardInput.Close()
    if ($null -eq $Credential) { $secret.Dispose() }
    $errors=$p.StandardError.ReadToEndAsync()
    $record=Join-Path $PSScriptRoot ("$Mode-$Variant-" + (Get-Date -Format 'HHmmss') + '.log')
    $writer=[IO.StreamWriter]::new($record,$false,[Text.UTF8Encoding]::new($false))
    try {
        while ($true) {
            if ($Reset8Min -and $Mode -eq 'trial') {
                $remaining=$observerDeadline-[DateTimeOffset]::Now
                if ($remaining -le [TimeSpan]::Zero) { throw [TimeoutException]::new('Trial observer deadline expired') }
                $line=$p.StandardOutput.ReadLineAsync().WaitAsync($remaining).GetAwaiter().GetResult()
            } else { $line=$p.StandardOutput.ReadLine() }
            if ($null -eq $line) { break }
            $writer.WriteLine($line)
            $writer.Flush()
        }
        if ($Reset8Min -and $Mode -eq 'trial') {
            $remainingMs=[int][Math]::Max(0,($observerDeadline-[DateTimeOffset]::Now).TotalMilliseconds)
            if (-not $p.WaitForExit($remainingMs)) { throw [TimeoutException]::new('Trial observer exit timed out') }
        }
        $p.WaitForExit()
        $writer.Write($errors.GetAwaiter().GetResult())
    } catch [TimeoutException] {
        if (-not $p.HasExited) { try { $p.Kill() } catch [InvalidOperationException] { } }
        throw
    } finally { $writer.Dispose() }
    Write-Host "Result $($p.ExitCode) in $record"
    exit $p.ExitCode
} finally { $p.Dispose() }
