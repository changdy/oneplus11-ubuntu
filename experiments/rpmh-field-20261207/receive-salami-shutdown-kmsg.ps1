param(
    [Parameter(Mandatory)][ValidatePattern('^rpmh-ram-\d{8}T\d{6}Z$')][string]$Build,
    [Parameter(Mandatory)][string]$Record,
    [ValidateRange(1, 600)][int]$Seconds = 330
)

$ErrorActionPreference = 'Stop'
$local = [Net.IPEndPoint]::new([Net.IPAddress]::Parse('192.168.77.10'), 0)
$peer = [Net.IPAddress]::Parse('192.168.77.2')
$connectDeadline = [DateTimeOffset]::UtcNow.AddSeconds(190)
$client = $null
do {
    try {
        $client = [Net.Sockets.TcpClient]::new($local)
        $client.ConnectAsync($peer, 17742).WaitAsync([TimeSpan]::FromSeconds(2)).GetAwaiter().GetResult()
        break
    } catch {
        if ($null -ne $client) { $client.Dispose() }
        $client = $null
        Start-Sleep -Milliseconds 750
    }
} while ([DateTimeOffset]::UtcNow -lt $connectDeadline)
if ($null -eq $client) { throw 'The temporary USB logger did not become reachable' }
$deadline = [DateTimeOffset]::UtcNow.AddSeconds($Seconds)
try {
    $stream = [IO.StreamReader]::new($client.GetStream())
    try {
        $header = $stream.ReadLineAsync().WaitAsync([TimeSpan]::FromSeconds(5)).GetAwaiter().GetResult()
        if ($header -cne "Salami shutdown log $Build") { throw 'Unexpected temporary image log identifier' }
        $header | Tee-Object -FilePath $Record
        while (($remaining = $deadline - [DateTimeOffset]::UtcNow) -gt [TimeSpan]::Zero) {
            try {
                $line = $stream.ReadLineAsync().WaitAsync($remaining).GetAwaiter().GetResult()
            } catch [TimeoutException] {
                break
            }
            if ($null -eq $line) { break }
            $line | Tee-Object -Append -FilePath $Record
        }
    } finally {
        $stream.Dispose()
    }
} finally {
    $client.Dispose()
}
