param([switch]$Driver,[switch]$Reset8Min,[switch]$IccErrors,[switch]$PanelReadback,[switch]$PanelFhd)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$fastboot = Join-Path $project 'build/host/android/platform-tools/fastboot.exe'
$image = Join-Path $project 'build/freeze-20261208/../rpmh-field-20261207/rpmh-bounded-claim-artifacts/boot-rpmh-ram.img'
$expectedHash='a585e9e797fbf8675d95e3d2e81b1e22bcb9aed7f8cc7561d841e74bd4f88a90'
if (($IccErrors -or $PanelReadback -or $PanelFhd) -and -not $Reset8Min) { throw 'The display candidate requires the protected trial' }
if ($Reset8Min) {
    if (-not $Driver) { throw 'Eight-minute reset requires the MDSS driver trial' }
    $profileData=& (Join-Path $PSScriptRoot 'get-protected-profile.ps1') -IccErrors:$IccErrors -PanelReadback:$PanelReadback -PanelFhd:$PanelFhd
    $image=Join-Path $PSScriptRoot "$($profileData.Directory)/boot-rpmh-ram.img"
    $expectedHash=$profileData.Sha256
} elseif ($Driver) {
    $image=Join-Path $project 'build/freeze-mdss-20261208/artifacts/boot-rpmh-ram.img'
    $expectedHash='c1d592219119a41c960a07289a6e750f1f5d507afc267a5c7dad8e1208d90810'
}
if ((Get-FileHash -LiteralPath $image -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expectedHash) {
    throw 'Unexpected temporary image checksum'
}

$events = Get-WinEvent -FilterHashtable @{
    LogName = 'Microsoft-Windows-Kernel-PnP/Device Management'
    Id = 1010
    StartTime = [datetime]'2026-12-06T14:59:09'
    EndTime = [datetime]'2026-12-06T14:59:13'
}
$xml = ($events | ForEach-Object { $_.ToXml() }) -join "`n"
$matches = [regex]::Matches($xml, '(?i)USB\\VID_18D1(?:&|&amp;)PID_D00D\\([0-9a-z]+)')
$ids = @($matches | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
if ($ids.Count -ne 1) { throw 'Trusted Fastboot device ID could not be verified' }
$device = $ids[0]

$deadline = (Get-Date).AddMinutes(5)
Write-Output "Waiting for the known phone in Fastboot at $(Get-Date -Format o)"
do {
    $present = @(& $fastboot devices)
    $match = $present | Where-Object { ($_ -split '\s+', 2)[0] -eq $device }
    if ($match) { break }
    Start-Sleep -Seconds 1
} while ((Get-Date) -lt $deadline)
if (-not $match) { throw 'Timed out waiting for the known phone in Fastboot' }

$expected = [ordered]@{product='kalama'; 'is-userspace'='no'; unlocked='yes'; 'current-slot'='a';
    'slot-unbootable:a'='no'; 'slot-successful:a'='yes'}
foreach ($name in $expected.Keys) {
    $response = (& $fastboot -s $device getvar $name 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0 -or $response -notmatch ('(?m)^' + [regex]::Escape($name) + ':\s*' + $expected[$name] + '\s*$')) {
        throw "Fastboot verification failed for $name"
    }
    Write-Output "$name = $($expected[$name])"
}
Write-Output "Starting temporary candidate at $(Get-Date -Format o)"
& $fastboot -s $device boot $image 2>&1
if ($LASTEXITCODE -ne 0) { throw 'Fastboot temporary boot failed' }
Write-Output "Fastboot temporary boot accepted at $(Get-Date -Format o)"
