[CmdletBinding()]
param(
    [ValidateRange(1, 3600)] [int] $Seconds = 300,
    [ValidateRange(100, 10000)] [int] $IntervalMs = 500,
    [string] $PortPath,
    [string] $OutputPath
)

$ErrorActionPreference = 'Stop'
$locations = @{}
$modes = @{
    '1d6b:0104' = 'linux-usb-gadget'
    '18d1:d00d' = 'fastboot'
    '05c6:9008' = 'qualcomm-edl-9008'
}

function Get-UsbParents {
    $present = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($device in (Get-PnpDevice -PresentOnly)) {
        if ($device.InstanceId -notmatch '^USB\\VID_([A-F0-9]{4})&PID_([A-F0-9]{4})\\') { continue }
        $id = ($Matches[1] + ':' + $Matches[2]).ToLowerInvariant()
        $null = $present.Add($device.InstanceId)
        if (-not $locations.ContainsKey($device.InstanceId)) {
            $prop = Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName DEVPKEY_Device_LocationPaths -ErrorAction SilentlyContinue
            $loc = @($prop.Data | Where-Object { $_ -match '#USB\(\d+\)$' } | Select-Object -First 1)
            if (-not $loc.Count) { continue }
            $locations[$device.InstanceId] = $loc[0]
        }
        [pscustomobject]@{ Id = $id; Port = $locations[$device.InstanceId] }
    }
    foreach ($key in @($locations.Keys)) {
        if (-not $present.Contains($key)) { $locations.Remove($key) }
    }
}

function Write-Record([string] $Message) {
    $line = [DateTimeOffset]::Now.ToString('o') + ' ' + $Message
    if ($OutputPath) { Add-Content -LiteralPath $OutputPath -Value $line -Encoding utf8 }
    Write-Output $line
}

$watch = [Diagnostics.Stopwatch]::StartNew()
$devices = @(Get-UsbParents)
if (-not $PortPath) {
    $announced = $false
    do {
        $ports = @($devices | Where-Object { $modes.ContainsKey($_.Id) } | Select-Object -ExpandProperty Port -Unique)
        if ($ports.Count -gt 1) { throw 'Multiple candidate ports are present. Specify the enrolled handset location with -PortPath.' }
        if ($ports.Count -eq 1) { $PortPath = $ports[0]; break }
        if (-not $announced) { Write-Record 'waiting for handset enumeration'; $announced = $true }
        if ($watch.Elapsed.TotalSeconds -ge $Seconds) { Write-Record 'no handset enumerated in this window'; return }
        Start-Sleep -Milliseconds $IntervalMs
        $devices = @(Get-UsbParents)
    } while ($true)
}

$previous = $null
$lastMs = 0
$maxGap = 0
$samples = 0
do {
    $ids = @($devices | Where-Object { $_.Port -eq $PortPath } | Select-Object -ExpandProperty Id -Unique)
    $state = if ($ids.Count) {
        ($ids | ForEach-Object {
            $mode = $modes[$_]
            if (-not $mode) { $mode = 'other-usb-mode' }
            "$mode $_"
        } | Sort-Object) -join ', '
    } else { 'absent' }
    $nowMs = $watch.ElapsedMilliseconds
    if ($samples -gt 0) { $maxGap = [Math]::Max([long]$maxGap, [long]($nowMs - $lastMs)) }
    $lastMs = $nowMs
    $samples++
    if ($state -ne $previous) {
        Write-Record $state
        $previous = $state
    }
    if ($nowMs -ge $Seconds * 1000) { break }
    Start-Sleep -Milliseconds $IntervalMs
    $devices = @(Get-UsbParents)
} while ($true)
Write-Record "samples=$samples max-gap-ms=$maxGap"
