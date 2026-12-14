param([Parameter(Mandatory)][ValidateSet('off','mm0','hold','driver')][string]$Variant,
    [switch]$CheckOnly,[switch]$LongIdle,[switch]$Reset8Min,[switch]$ObservePanel,[switch]$IccErrors,[switch]$PanelReadback,[switch]$PanelFhd)
$ErrorActionPreference='Stop'
if ($PanelFhd) { $PanelReadback=$true }
if ($LongIdle -and $Variant -ne 'driver') { throw 'Long blank requires the driver RAM trial' }
if ($Reset8Min -and $Variant -ne 'driver') { throw 'Eight-minute reset requires the MDSS driver trial' }
if ($ObservePanel -and ($LongIdle -or -not $Reset8Min -or $Variant -ne 'driver')) { throw 'Panel observation requires the protected driver trial without long blanking' }
if ($IccErrors -and -not $Reset8Min) { throw 'The ICC error candidate requires the protected trial' }
if ($PanelReadback -and (-not $ObservePanel -or -not $Reset8Min)) { throw 'Panel readback requires a protected observation' }
$project=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Set-Location -LiteralPath $project
$field=Join-Path $project 'build/rpmh-field-20261207'
$directory=@{off='modem-off-artifacts';mm0='mm0-artifacts';hold='../rpmh-field-20261207/rpmh-bounded-claim-artifacts';driver='../freeze-mdss-20261208/artifacts'}[$Variant]
$receiveSeconds=330
$watchMinutes=8
if ($Reset8Min) {
    $protected=& (Join-Path $PSScriptRoot 'get-protected-profile.ps1') -IccErrors:$IccErrors -PanelReadback:$PanelReadback -PanelFhd:$PanelFhd
    $directory=$protected.Directory
    $receiveSeconds=570
    $watchMinutes=11
}
$art=Join-Path $PSScriptRoot $directory
$build=(Get-Content -Raw (Join-Path $art 'build-id.txt')).Trim()
foreach ($entry in (Get-Content (Join-Path $art 'SHA256SUMS'))) {
    $hash,$leaf=$entry -split '  ',2
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $art $leaf)).Hash -ne $hash) { throw "Artifact mismatch: $leaf" }
}
$qemu=@{off='qemu-modem-off';mm0='qemu-mm0';hold='qemu-bounded';driver='../freeze-mdss-20261208/qemu'}[$Variant]
if ($Reset8Min) { $qemu=Join-Path $protected.Directory '../qemu' }
$qlog=Join-Path $PSScriptRoot "$qemu/ram-positive-qemu.txt"
if (-not (Select-String -LiteralPath $qlog -SimpleMatch 'SALAMI_RPMH_HUNG_TASK_QEMU_PASS' -Quiet)) { throw 'QEMU warm-boot proof missing' }
$preflightName="preflight-$Variant.ps1"
$preflightCandidate='Rpmh'
$bootName="boot-$Variant.ps1"
$bootOptions=@{}
if ($Variant -eq 'driver') {
    $preflightName='preflight-hold.ps1'
    $preflightCandidate='Driver'
    $bootName='boot-hold.ps1'
    $bootOptions=@{Driver=$true}
    $expectedBuild='rpmh-ram-20261208T015006Z'
    $expectedSha='c1d592219119a41c960a07289a6e750f1f5d507afc267a5c7dad8e1208d90810'
    if ($Reset8Min) {
        $expectedBuild=$protected.Build
        $expectedSha=$protected.Sha256
        $preflightCandidate='Driver8'
        $bootOptions.Reset8Min=$true
        if ($IccErrors -or $PanelReadback) {
            $preflightCandidate='DriverIcc'
            $bootOptions.IccErrors=$true
            foreach ($fault in 'memory','registers','clock') {
                $coldLog=Join-Path $project "build/mdss-cold-vote-20261208/candidate-salami-$fault.log"
                if (-not (Select-String -LiteralPath $coldLog -SimpleMatch "COLD_RECOVERY_PASS candidate salami fault=$fault" -Quiet)) { throw "Missing cold recovery result for $fault" }
                $probeLog=Join-Path $project "build/mdss-probe-20261208/after-salami-$fault.log"
                if (-not (Select-String -LiteralPath $probeLog -SimpleMatch "PROBE_RECOVERY_PASS after salami $fault" -Quiet)) { throw "Missing checked MDSS recovery for $fault" }
            }
        }
        if ($PanelReadback) {
            $preflightCandidate='DriverPanel'
            $bootOptions.PanelReadback=$true
            if ($PanelFhd) {
                $preflightCandidate='DriverFhd'
                $bootOptions.PanelFhd=$true
                $modeProof=Join-Path $art '../compare-qemu.txt'
                if (-not (Select-String -LiteralPath $modeProof -SimpleMatch "FHD_MODE_VERIFIED $expectedSha" -Quiet)) { throw 'Missing FHD mode and packet verification for this boot image' }
            }
            $proof=Join-Path $art '../mock-panel.log'
            foreach ($mark in 'PANEL_DCS_READBACK_PASS','PANEL_MODEL_ID_PASS') {
                if (-not (Select-String -LiteralPath $proof -Pattern "^$mark " -Quiet)) { throw "Missing panel reply verification: $mark" }
            }
            foreach ($test in 'positive','negative','incompatible','orderly','stalled') {
                $log=Join-Path $art "../qemu/$test.log"
                if (-not (Select-String -LiteralPath $log -SimpleMatch "${test}: all six simulated disks unchanged" -Quiet)) { throw "Missing full QEMU verification: $test" }
            }
        }
        if ((Get-Content -Raw -LiteralPath (Join-Path $art 'trial-reset.txt')).Trim() -cne '8min') { throw 'Wrong reset profile' }
    }
    if ($build -cne $expectedBuild -or
        (Get-FileHash -LiteralPath (Join-Path $art 'boot-rpmh-ram.img')).Hash.ToLowerInvariant() -cne $expectedSha -or
        (Get-Content -Raw -LiteralPath (Join-Path $art 'trial-modem.txt')).Trim() -cne 'on') { throw 'Unexpected MDSS candidate' }
    foreach ($board in 'salami','other') {
        $driverLog=Join-Path $project "build/freeze-mdss-20261208/sim-$board.txt"
        if (-not (Select-String -LiteralPath $driverLog -SimpleMatch "SALAMI_MDSS_DRIVER_QEMU_PASS $board" -Quiet)) { throw "Missing driver QEMU result: $board" }
    }
}
$schedule=if ($LongIdle) { 'long' } else { 'short' }
if ($ObservePanel) { $schedule='panel' }
if ($CheckOnly) {
    $observer=& (Join-Path $PSScriptRoot 'phone-admin.ps1') -Mode trial -Variant $Variant -LongIdle:$LongIdle -Reset8Min:$Reset8Min -ObservePanel:$ObservePanel -IccErrors:$IccErrors -PanelReadback:$PanelReadback -PanelFhd:$PanelFhd -RenderTrial
    if ($observer -match '__SCHEDULE__|__FIELD_LONG_BLANK__|__MODE__|__KMSG_RELAY_BASE64__|__FIELD_STACK_OBSERVER__|__RESET_GUARD__|__RELAY_SECONDS__' -or -not $observer.Contains("build=$build")) { throw 'Unresolved RAM observer' }
    if ($Reset8Min -and (-not $observer.Contains('test -d /sys/module/salami_trial_reset') -or -not $observer.Contains('--seconds 570'))) { throw 'Incomplete protected observer' }
    if ($LongIdle -and -not $observer.Contains('LONG_BLANK_SOFTWARE_PASS')) { throw 'Missing long blank observer' }
    if ($ObservePanel -and (-not $observer.Contains("if [ 'panel' = panel ]; then moments=''; fi") -or -not $observer.Contains('PANEL_SAMPLE') -or $observer.Contains('__FIELD_PANEL__'))) { throw 'Incomplete passive panel observation' }
    $displayPlan=if ($ObservePanel) { 'passive panel and input observation' } else { "$schedule blanking" }
    if ($ObservePanel -and (-not $observer.Contains('PANEL_INPUT_TOUCH_FRAMES') -or -not $observer.Contains('PANEL_PARENT_UNBOUND'))) { throw 'Missing panel input or driver binding observations' }
    if ($observer.Contains('__FIELD_DCS_READ__') -or $observer.Contains('with open(status_files[0]') -ne $PanelReadback.IsPresent) { throw 'Unexpected DCS observation plan' }
    if ($PanelReadback -and (-not $observer.Contains('with open(id_file') -or -not $observer.Contains('power in ("0x9f", "0x9d")'))) { throw 'Missing conditional model identification' }
    if ($observer.Contains("<<'SALAMI_DPU_IRQS'") -ne $PanelReadback.IsPresent) { throw 'Unexpected DPU IRQ observation plan' }
    if ($ObservePanel) {
        $capture=(Get-Command (Join-Path $PSScriptRoot 'gui-case.ps1')).Parameters['Build'].Attributes
        $accepted=@($capture | Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] })
        if ($accepted.Count -ne 1 -or $build -cnotin $accepted[0].ValidValues) { throw "Screenshot capture does not accept $build" }
    }
    Write-Output "Host checks passed for $build ($displayPlan, kernel log ${receiveSeconds}s, return monitor ${watchMinutes}min)"
    return
}
$profileLabel=if ($PanelFhd) { 'driver-fhd' } elseif ($PanelReadback) { 'driver-readback' } elseif ($IccErrors) { 'driver-icc' } else { $Variant }
$run=$profileLabel + '-' + $schedule + '-' + (Get-Date -Format 'HHmmss')
$known=Join-Path $project 'build/userdata-install-20261205/ready-c/usb-known-hosts'
$identity=Join-Path $project 'build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519'
$ssh=@('-4','-o','BatchMode=yes','-o','HostKeyAlias=192.168.77.2','-o','ConnectTimeout=3','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=yes','-o',"UserKnownHostsFile=$known",'-i',$identity,'salami@192.168.77.2')
$auth=Read-Host 'Phone sudo (private input)' -AsSecureString
try {
    $deadline=[DateTimeOffset]::Now.AddMinutes(4)
    $previousBootId=''
    $readyProbe='test "$(findmnt -rn -o SOURCE,FSTYPE /)" = "/dev/sda14 ext4" && test "$(uname -r)" = 7.3.5-salami-phosh-adsp && mmcli -L | grep -q /Modem/ && echo READY'
    if ($Reset8Min) { $readyProbe+=' && cat /proc/sys/kernel/random/boot_id' }
    do {
        $reply=@(& ssh.exe @ssh $readyProbe 2>$null)
        $ready=$LASTEXITCODE -eq 0 -and $reply.Count -ge 1 -and $reply[0] -ceq 'READY'
        if ($Reset8Min) {
            $ready=$ready -and $reply.Count -eq 2 -and $reply[1] -cmatch '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            if ($ready) { $previousBootId=$reply[1] }
        }
        if ($ready) { break }
        Start-Sleep -Seconds 2
    } while ([DateTimeOffset]::Now -lt $deadline)
    if (-not $ready) { throw 'The paired installed system did not become ready' }
    & (Join-Path $PSScriptRoot $preflightName) -Candidate $preflightCandidate | Tee-Object -FilePath (Join-Path $PSScriptRoot "$run-preflight.txt")
    if ($LASTEXITCODE -ne 0) { throw 'Stock preflight failed' }
    & (Join-Path $PSScriptRoot 'phone-admin.ps1') -Mode prepare -Variant $Variant -Credential $auth
    if ($LASTEXITCODE -ne 0) { throw 'Orderly bootloader request failed' }
    & (Join-Path $PSScriptRoot $bootName) @bootOptions 2>&1 | Tee-Object -FilePath (Join-Path $PSScriptRoot "$run-fastboot.txt")
    $receiver=Start-ThreadJob -ArgumentList $field,$build,(Join-Path $PSScriptRoot "$run-kmsg.txt"),$receiveSeconds -ScriptBlock {
        param($field,$build,$dest,$seconds)
        & (Join-Path $field 'receive-salami-shutdown-kmsg.ps1') -Build $build -Record $dest -Seconds $seconds
    }
    $watch=Start-ThreadJob -ArgumentList $project,$field,$build,(Join-Path $PSScriptRoot "$run-return.txt"),$watchMinutes,$previousBootId -ScriptBlock {
        param($project,$field,$build,$dest,$minutes,$previous)
        Set-Location -LiteralPath $project
        & (Join-Path $field 'watch-ram-trial-return.ps1') -TrialBuild $build -Record $dest -Ipv4 -Minutes $minutes -PreviousBootId $previous
        if ($LASTEXITCODE -eq 2) { throw 'Return to the installed system was not observed' }
    }
    if ($Variant -in 'mm0','hold' -or $ObservePanel) {
        $gui=Start-ThreadJob -ArgumentList (Join-Path $PSScriptRoot 'gui-case.ps1'),$auth,$build,($ObservePanel.IsPresent) -ScriptBlock {
            param($path,$auth,$build,$only)
            & $path -Credential $auth -Build $build -DisplayOnly:$only
        }
    }
    $observerExit=0
    try {
        & (Join-Path $PSScriptRoot 'phone-admin.ps1') -Mode trial -Variant $Variant -Credential $auth -LongIdle:$LongIdle -Reset8Min:$Reset8Min -ObservePanel:$ObservePanel -IccErrors:$IccErrors -PanelReadback:$PanelReadback -PanelFhd:$PanelFhd
        $observerExit=$LASTEXITCODE
    } finally {
        $null=Wait-Job $watch,$receiver -Timeout ($watchMinutes*60+20)
        Get-Job -Id $watch.Id,$receiver.Id | Select-Object Name,State
        $returnEvidence=Join-Path $PSScriptRoot "$run-return.txt"
        if (Test-Path -LiteralPath $returnEvidence) { Get-Content -LiteralPath $returnEvidence -Tail 1 }
        if ($watch.State -ne 'Completed') { throw 'Return to the installed system was not confirmed; see the return log' }
        if ($ObservePanel -and $gui) {
            $guiLog=Join-Path $PSScriptRoot "$run-gui.txt"
            "Capture job state: $($gui.State)" | Set-Content -LiteralPath $guiLog
            Receive-Job -Job $gui -ErrorAction Continue 2>&1 | Add-Content -LiteralPath $guiLog
        }
    }
    if ($observerExit -ne 0) {
        $returned=$Reset8Min -and $observerExit -in -1,255 -and (Test-Path -LiteralPath $returnEvidence) -and
            (Select-String -LiteralPath $returnEvidence -SimpleMatch 'Observed trial and installed Ubuntu return.' -Quiet)
        if (-not $returned) { throw "Trial observer exited with $observerExit; see the return log" }
        Write-Output 'The trial SSH ended during the change of boot. A new installed Ubuntu boot was independently verified.'
    }
} finally { $auth.Dispose() }
