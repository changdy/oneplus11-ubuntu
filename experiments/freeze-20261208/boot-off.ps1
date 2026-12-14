$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$fastboot = Join-Path $project 'build/host/android/platform-tools/fastboot.exe'
$image = Join-Path $project 'build/freeze-20261208/modem-off-artifacts/boot-rpmh-ram.img'
if ((Get-FileHash -LiteralPath $image -Algorithm SHA256).Hash.ToLowerInvariant() -cne
    '97a40f0c0a0a8ca9db98f6708a4b6b3dc05733859b2d47b00a88ece4679277a4') {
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
