param(
    [ValidateSet('Ipa', 'Rpmh', 'Driver', 'Driver8','DriverIcc','DriverPanel','DriverFhd')][string]$Candidate = 'Ipa',[switch]$Ipv6
)

$ErrorActionPreference = 'Stop'
$field = $PSScriptRoot
$project = (Resolve-Path -LiteralPath (Join-Path $field '../..')).Path
$variants = @{
    Driver = @{
        Directory = '../freeze-mdss-20261208/artifacts'
        Build = 'rpmh-ram-20261208T015006Z'
        Sha256 = 'c1d592219119a41c960a07289a6e750f1f5d507afc267a5c7dad8e1208d90810'
    }
    Ipa = @{
        Directory = 'ipa-gsi-irq-lock-artifacts'
        Build = 'rpmh-ram-20261207T143225Z'
        Sha256 = '5c55d112d011c64078dd4148e1b185a3849efd14d220a89c939fb444e91a1d1a'
    }
    Rpmh = @{
        Directory = '../rpmh-field-20261207/rpmh-bounded-claim-artifacts'
        Build = 'rpmh-ram-20261207T145241Z'
        Sha256 = 'a585e9e797fbf8675d95e3d2e81b1e22bcb9aed7f8cc7561d841e74bd4f88a90'
    }
}
$selected = if ($Candidate -in 'Driver8','DriverIcc','DriverPanel','DriverFhd') {
    & (Join-Path $field 'get-protected-profile.ps1') -IccErrors:($Candidate -eq 'DriverIcc') -PanelReadback:($Candidate -eq 'DriverPanel') -PanelFhd:($Candidate -eq 'DriverFhd')
} else { $variants[$Candidate] }
$artifact = Join-Path $field $selected.Directory
$bootImage = Join-Path $artifact 'boot-rpmh-ram.img'
if ((Get-Content -LiteralPath (Join-Path $artifact 'build-id.txt') -Raw).Trim() -cne $selected.Build) {
    throw 'Unexpected temporary image build ID'
}
if ((Get-FileHash -LiteralPath $bootImage -Algorithm SHA256).Hash.ToLowerInvariant() -cne $selected.Sha256) {
    throw 'Unexpected temporary image SHA-256'
}

$firmware = Join-Path $project 'build/userdata-cos15-mobile-20261205/COS15-MODEM-SHA256SUMS'
if ((Get-FileHash -LiteralPath $firmware -Algorithm SHA256).Hash.ToLowerInvariant() -cne
    'ee573e86af0c00270cb4297eb5769ce025725a7af9c3abf6986a2990001fc0cb') {
    throw 'Unexpected ColorOS 15 modem firmware manifest SHA-256'
}
$hashes = @(Get-Content -LiteralPath $firmware)
if ($hashes.Count -ne 40 -or @($hashes | Where-Object {
    $_ -cnotmatch '^[a-f0-9]{64}  \./(?:ipa_fws|modem|modem_dtb)\.(?:b[0-9]{2}|mdt)$'
}).Count -ne 0) {
    throw 'Expected the verified ColorOS 15 modem firmware manifest'
}

$knownHosts = Join-Path $project 'build/userdata-install-20261205/ready-c/usb-known-hosts'
$identity = Join-Path $project 'build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519'
$remoteCheck = @'
set -eu
model=$(tr -d '\000' </sys/firmware/devicetree/base/model)
test "$model" = 'OnePlus 11 (salami)'
test "$(uname -r)" = 7.3.5-salami-phosh-adsp
test "$(cat /etc/salami-userdata-build)" = phb110-ubuntu-userdata-20261205T050700Z
test "$(findmnt -rn -o SOURCE,FSTYPE /)" = '/dev/sda14 ext4'
test ! -e /run/salami-userdata-trial/boot-id
test ! -e /run/salami-voice-ram/boot-id
printf '%s\n' "$model"
uname -r
findmnt -rn -o SOURCE,FSTYPE /
cat /etc/salami-userdata-build
cat /proc/uptime
sed 's/\r$//' | (cd /usr/lib/firmware/qcom/sm8550/oneplus/salami && sha256sum --strict --check --quiet)
printf '%s\n' '40 ColorOS 15 modem and IPA firmware files matched'
session=$(loginctl show-seat seat0 -p ActiveSession --value)
if test -n "$session"; then
    loginctl show-session "$session" -p Class -p Type -p State -p LockedHint
fi
systemctl show ModemManager.service -p Id -p ActiveState -p NRestarts -p Wants
systemctl show 81voltd.service -p Id -p ActiveState -p UnitFileState
'@

Write-Output "Candidate $($selected.Build) SHA-256 $($selected.Sha256)"
$ssh = @('-o', 'HostKeyAlias=192.168.77.2', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=4',
    '-o', 'IdentitiesOnly=yes', '-o', 'StrictHostKeyChecking=yes', '-o', "UserKnownHostsFile=$knownHosts",
    '-i', $identity, 'salami@192.168.77.2')
function Get-SalamiUsbPeer {
    if ($env:SALAMI_USB_IPV6 -notmatch '^fe80:[0-9a-f:]+%[0-9]+$') {
        throw 'Set SALAMI_USB_IPV6 to the paired USB link-local address with interface index.'
    }
    return "salami@$env:SALAMI_USB_IPV6"
}
if ($Ipv6) { $ssh[-1]=(Get-SalamiUsbPeer); $ssh=@('-6') + $ssh }
($hashes -join "`n") | & ssh.exe @ssh $remoteCheck
if ($LASTEXITCODE -ne 0) {
    throw "Read-only Ubuntu preflight failed with SSH exit $LASTEXITCODE"
}
