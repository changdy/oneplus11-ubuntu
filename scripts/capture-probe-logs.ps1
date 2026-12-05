[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$BuildIdFile,
    [Parameter(Mandatory)] [string]$OutputDirectory,
    [ValidateRange(5, 360)] [int]$Seconds = 220,
    [uri]$Endpoint = 'http://192.168.77.2:8080/'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (!$Endpoint.IsAbsoluteUri -or $Endpoint.Scheme -ne 'http' -or
    $Endpoint.Host -notin @('192.168.77.2', '127.0.0.1') -or
    $Endpoint.PathAndQuery -ne '/' -or $Endpoint.UserInfo -or $Endpoint.Fragment) {
    throw 'Use the probe HTTP address or a loopback test endpoint.'
}

$expected = (Get-Content -LiteralPath $BuildIdFile -Raw).Trim()
if ($expected -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$') {
    throw 'The build ID file must contain one probe build ID.'
}
$output = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
$latest = (New-Item -ItemType Directory -Path (Join-Path $output 'latest')).FullName
$timeline = Join-Path $output 'timeline.tsv'
"utc_time`tstate" | Set-Content -LiteralPath $timeline

$handler = [Net.Http.HttpClientHandler]::new()
$handler.UseProxy = $false
$handler.AllowAutoRedirect = $false
$client = [Net.Http.HttpClient]::new($handler)
$client.Timeout = [TimeSpan]::FromSeconds(2)
$client.MaxResponseContentBufferSize = 4MB

function Read-ProbeFile([string]$Name) {
    $response = $client.GetAsync([uri]::new($Endpoint, $Name)).GetAwaiter().GetResult()
    try {
        if ($response.StatusCode -eq [Net.HttpStatusCode]::NotFound) { return $null }
        $null = $response.EnsureSuccessStatusCode()
        return $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    } finally {
        $response.Dispose()
    }
}

function Save-ProbeFile([string]$Directory, [string]$Name, [string]$Value) {
    $target = Join-Path $Directory $Name
    $temporary = "$target.tmp"
    [IO.File]::WriteAllText($temporary, $Value)
    Move-Item -LiteralPath $temporary -Destination $target -Force
}

$files = if ($expected.StartsWith('phb110-cos15-ufs-ro-')) {
    'report.txt','ufs-state.txt'
} else {
    'usb-events.txt','usb-state.txt','dmesg.txt','init.log','compatible.txt','uname.txt','disks-ro.txt','radio-state.txt'
}
$state = ''
$connection = 0
$elapsed = [Diagnostics.Stopwatch]::StartNew()
try {
    while ($elapsed.Elapsed.TotalSeconds -lt $Seconds) {
        $sample = $null
        $observed = 'unreachable'
        try {
            $id = Read-ProbeFile 'build-id.txt'
            if ($null -ne $id -and $id.Trim() -ceq $expected) {
                $snapshot = [ordered]@{'build-id.txt' = $id}
                foreach ($name in $files) {
                    $value = Read-ProbeFile $name
                    if ($null -ne $value) { $snapshot[$name] = $value }
                }
                $lastId = Read-ProbeFile 'build-id.txt'
                if ($null -ne $lastId -and $lastId.Trim() -ceq $expected) {
                    if ($snapshot.Contains('dmesg.txt') -or $snapshot.Contains('usb-state.txt') -or
                        $snapshot.Contains('usb-events.txt') -or $snapshot.Contains('report.txt')) {
                        $sample = $snapshot
                        $observed = 'connected'
                    } else {
                        $observed = 'waiting-for-logs'
                    }
                } else {
                    $observed = 'unconfirmed-build'
                }
            } else {
                $observed = 'unconfirmed-build'
            }
        } catch {
            $observed = 'unreachable'
        }

        $firstSample = $null -ne $sample -and $state -ne 'connected'
        if ($observed -ne $state) {
            $state = $observed
            "$([DateTimeOffset]::UtcNow.ToString('o'))`t$state" | Add-Content -LiteralPath $timeline
            Write-Host $state
        }
        if ($null -ne $sample) {
            if ($firstSample) {
                $connection++
                $snapshotName = 'connection-{0:000}' -f $connection
                $saved = (New-Item -ItemType Directory -Path (Join-Path $output $snapshotName)).FullName
            }
            foreach ($entry in $sample.GetEnumerator()) {
                Save-ProbeFile $latest $entry.Key $entry.Value
                if ($firstSample) { Save-ProbeFile $saved $entry.Key $entry.Value }
            }
        }
        Start-Sleep -Milliseconds 900
    }
} finally {
    $client.Dispose()
}

if ($connection -eq 0) { throw "No logs from $expected were captured. See $timeline." }
Write-Output "Captured $connection connection(s). Logs: $output"
