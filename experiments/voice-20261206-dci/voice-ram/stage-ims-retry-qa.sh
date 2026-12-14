# Sourced while building the disposable six-disk guest. Its modem and network are simulated.
copy_executable /usr/bin/python3.14
copy_executable /usr/bin/journalctl
copy_executable /usr/bin/mount
cp -a "$base/usr/lib/python3.14" "$root/usr/lib/"
ln -s python3.14 "$root/usr/bin/python3"
for applet in sleep tr timeout tail sed uname; do ln -s ../../bin/busybox "$root/usr/bin/$applet"; done
units=$root/etc/systemd/system
fixture=$root/usr/local/libexec
mkdir -p "$units/ram-voice-watchdog-qa.target.wants" "$fixture"
printf 'OnePlus 11 (salami)\0' > "$fixture/model"
cat > "$fixture/ims-state" <<'SH'
#!/bin/sh
printf 'registration: unregistered\nvoice service: not reported\nIMS data session: inactive\n'
SH
cat > "$units/ModemManager.service" <<'UNIT'
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/mount --bind /usr/local/libexec/model /sys/firmware/devicetree/base/model
ExecStart=/usr/bin/mount --bind /usr/local/libexec/ims-state /usr/lib/salami/check-ims
ExecStart=/bin/busybox modprobe snd-pcm
UNIT
cat > "$units/81voltd.service" <<'UNIT'
[Unit]
After=ModemManager.service
[Service]
Type=simple
ExecStart=/usr/local/libexec/dcm-requests
StandardOutput=journal
UNIT
cat > "$fixture/dcm-requests" <<'SH'
#!/bin/sh
echo 'DCM-TRACE RX node=0 message=0x0020 flags=0 bytes=58 length_ok=1'
echo 'Failed to connect: GDBus.Error:org.freedesktop.ModemManager1.Error.Core.Cancelled: operation cancelled'
exec sleep 150
SH
cat > "$root/usr/bin/busctl" <<'SH'
#!/bin/sh
printf '%s\n' '{"type":"ao","data":[]}'
SH
cat > "$root/usr/bin/mmcli" <<'SH'
#!/bin/sh
set -eu
m=/org/freedesktop/ModemManager1/Modem/5
b=/org/freedesktop/ModemManager1/Bearer
case "$1/$2" in
    -L/-J) printf '{"modem-list":["%s"]}\n' "$m" ;;
    -m/"$m") state=connected; reg=home
        if [ ! -f /run/qa-first-lookup ]; then
            state=enabling; reg=idle; : > /run/qa-first-lookup
        fi
        printf '{"modem":{"generic":{"primary-port":"qrtr0","state":"%s","bearers":["%s/0","%s/1"]},"3gpp":{"registration-state":"%s"}}}\n' "$state" "$b" "$b" "$reg" ;;
    -b/"$b/0") test "$3" = -J
        echo '{"bearer":{"properties":{"apn":"ctnet","ip-type":"ipv4v6"},"status":{"connected":"yes"}}}' ;;
    -b/"$b/1") if [ "$3" = -J ]; then
            echo '{"bearer":{"properties":{"apn":"ims","ip-type":"ipv6"},"status":{"connected":"no"}}}'
        else
            test "$3" = --connect
            echo request >> /run/qa-ims-connects
            echo 'org.freedesktop.ModemManager1.Error.MobileEquipment.Failed: prefix-unavailable' >&2
            exit 1
        fi ;;
    *) exit 2 ;;
esac
SH
chmod 755 "$fixture/"{ims-state,dcm-requests} "$root/usr/bin/"{mmcli,busctl}
ln -s ../ModemManager.service "$units/ram-voice-watchdog-qa.target.wants/"
ln -s ../salami-ims-retry-field.service "$units/ram-voice-watchdog-qa.target.wants/"
cat > "$units/ims-retry-witness.service" <<'UNIT'
[Unit]
After=salami-ims-retry-field.service
[Service]
Type=simple
ExecStart=/usr/local/libexec/witness-retry
StandardOutput=journal+console
UNIT
cat > "$fixture/witness-retry" <<'SH'
#!/bin/sh
log=/run/salami-voice-ram/ims-field.log
for tick in $(/bin/busybox seq 1 82); do
    if [ -f "$log" ] && grep -Fq 'recent bearer diagnostic prefix-unavailable' "$log"; then
        [ "$(/bin/busybox wc -l < /run/qa-ims-connects)" -eq 1 ] || exit 1
        if [ -f /etc/expect-carrier-call ]; then
            /bin/busybox sha256sum -c /etc/expect-carrier-call || exit 1
            if [ -f /etc/expect-distro-modem ]; then
                if /usr/bin/systemctl show ModemManager -p Environment --value | grep -Fq MM_SALAMI_IMS_DIAL; then exit 1; fi
                echo 'CARRIER_QEMU: published distro ModemManager verified with default dial parameters'
            else
                /usr/bin/systemctl show ModemManager -p Environment --value | grep -Fwq "$(cat /etc/expect-dial-setting)" || exit 1
            fi
            if [ -e /etc/expect-ram-number ]; then
                config=/usr/lib/tmpfiles.d/salami-voice-number.conf
                file=/run/salami-voice-ram/dial-number
                /usr/bin/systemd-tmpfiles --create "$config" || exit 1
                [ -f "$file" ] && [ ! -s "$file" ] || exit 1
                [ "$(/bin/busybox stat -c %u:%g:%a "$file")" = 1000:1000:600 ] || exit 1
                echo fixture > "$file"
                /usr/bin/systemd-tmpfiles --create "$config" || exit 1
                [ "$(cat "$file")" = fixture ] || exit 1
                : > "$file"
                echo 'CARRIER_QEMU: private empty setting created, survives a repeated tmpfiles run'
            fi
            test -x /usr/lib/salami/observe-carrier-call || exit 1
            test -e /etc/systemd/system/multi-user.target.wants/salami-carrier-observe.service || exit 1
            echo 'CARRIER_QEMU: pinned dial candidate, selected number and passive observer verified'
        fi
        grep -F 'FIELD_RETURN: guarded warm reset armed' "$log" || exit 1
        grep -F 'retrying DCM-assigned IPv6 IMS bearer 1 after LTE registration' "$log" || exit 1
        grep -F 'exit=1 connected=no' "$log" || exit 1
        echo 'FIELD_RETRY_QEMU: one IMS connection requested and failure cause captured'
        exit 0
    fi
    sleep 1
done
cat "$log" || :
exit 1
SH
chmod 755 "$fixture/witness-retry"
ln -s ../ims-retry-witness.service "$units/ram-voice-watchdog-qa.target.wants/"
cat > "$units/salami-voice-ram-return.timer.d/qa-clock.conf" <<'UNIT'
[Timer]
OnBootSec=
OnActiveSec=80s
UNIT
# The field service arms the packaged return action itself.
sed -i '/^if \[ -x \/usr\/lib\/salami\/field-return.sh/,/^fi$/d' "$root/etc/ram-voice-watchdog-witness.sh"
if [[ ${SALAMI_TEST_CARRIER_CALL:-0} == 1 ]]; then
    printf '%s  /usr/sbin/ModemManager\n' 22ba6fe9c649ac881822108d3cccd3953bd35e1a2d321f0139a1b6b12d89c3ed > "$root/etc/expect-carrier-call"
    echo MM_SALAMI_IMS_DIAL_NUMBER=10000 > "$root/etc/expect-dial-setting"
elif [[ ${SALAMI_TEST_CARRIER_CALL:-0} == selected ]]; then
    if [[ ${SALAMI_VOICE_RAM_PUBLISHED:-0} == 1 ]]; then
        sed 's|  usr/|  /usr/|' "$payload/../normal-duplex-20261206/published-modem.sha256" > "$root/etc/expect-carrier-call"
        : > "$root/etc/expect-distro-modem"
    else
        printf '%s  /usr/sbin/ModemManager\n' d43f6e75c85543ad0eebbdbaf3374e3b7c0d576920e061f31a819a9484dc778d > "$root/etc/expect-carrier-call"
    fi
    if [[ ${SALAMI_TEST_VOICE_CALL_SIGNALS:-0} == 1 ]]; then
        read -r observer_digest _ < <(sha256sum "$payload/../../../scripts/observe-salami-outgoing-call.py")
        printf '%s  /usr/lib/salami/observe-carrier-call\n' "$observer_digest" >> "$root/etc/expect-carrier-call"
    fi
    if [[ -n ${SALAMI_VOICE_TX_MANIFEST:-} ]]; then
        sed 's|  usr/|  /usr/|' "$SALAMI_VOICE_TX_MANIFEST" >> "$root/etc/expect-carrier-call"
    fi
    echo MM_SALAMI_IMS_DIAL_FROM_RAM=1 > "$root/etc/expect-dial-setting"
    : > "$root/etc/expect-ram-number"
    copy_executable /usr/bin/systemd-tmpfiles
    printf 'salami:x:1000:1000::/home/salami:/bin/sh\n' >> "$root/etc/passwd"
    printf 'salami:x:1000:\n' >> "$root/etc/group"
fi
