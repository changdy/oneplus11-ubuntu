#!/usr/bin/env bash
# Add the candidate's real ARM64 systemd programs to the small QEMU fixture.
set -euo pipefail
base=$1
root=$2
loader=/lib/ld-linux-aarch64.so.1

copy_file() {
    local path=$1
    install -D -m "$(stat -Lc '%a' "$base$path")" "$base$path" "$root$path"
}

copy_executable() {
    local executable=$1 dependencies library
    copy_file "$executable"
    dependencies=$(qemu-aarch64-static -L "$base" "$base$loader" --list "$base$executable")
    if [[ $dependencies == *'not found'* ]]; then
        printf '%s\n' "$dependencies" >&2
        exit 1
    fi
    while read -r library; do
        copy_file "${library#"$base"}"
    done < <(awk '$2 == "=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' <<< "$dependencies")
}

copy_file "$loader"
for executable in /usr/lib/systemd/systemd /usr/lib/systemd/systemd-executor \
                  /usr/lib/systemd/systemd-shutdown \
                  /usr/bin/systemctl /usr/lib/systemd/systemd-journald \
                  /usr/lib/aarch64-linux-gnu/libmount.so.1 /usr/lib/aarch64-linux-gnu/libkmod.so.2 \
                  /usr/lib/aarch64-linux-gnu/libseccomp.so.2 /usr/lib/aarch64-linux-gnu/libbpf.so.1; do
    copy_executable "$executable"
done
cp -a "$base/usr/lib/systemd/system" "$root/usr/lib/systemd/"
copy_file /usr/lib/os-release
ln -s ../usr/lib/os-release "$root/etc/os-release"
: > "$root/etc/machine-id"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$root/etc/passwd"
printf 'root:x:0:\n' > "$root/etc/group"
mkdir -p "$root/etc/systemd/system" "$root/var/log" "$root/tmp" "$root/root" "$root/dev/shm"
cat > "$root/etc/systemd/system/ram-voice-watchdog-qa.target" <<'UNIT'
[Unit]
Description=Salami RAM voice watchdog test
DefaultDependencies=no
Requires=timers.target ram-voice-watchdog-witness.service
After=timers.target
UNIT
cat > "$root/etc/systemd/system/ram-voice-watchdog-witness.service" <<'UNIT'
[Unit]
Description=Verify the real RAM voice return timer is armed
DefaultDependencies=no
After=salami-voice-ram-return.timer
Before=ram-voice-watchdog-qa.target

[Service]
Type=oneshot
ExecStart=/bin/busybox sh /etc/ram-voice-watchdog-witness.sh
StandardOutput=tty
StandardError=tty
TTYPath=/dev/console
UNIT
cat > "$root/etc/ram-voice-watchdog-witness.sh" <<'SH'
set -eu
test -f /run/salami-voice-ram/boot-id
/usr/bin/systemctl is-active --quiet salami-voice-ram-return.timer
/usr/bin/systemctl show --property=ActiveState,SubState,TimersMonotonic salami-voice-ram-return.timer
echo 'VOICE_RAM_QEMU: real systemd armed the 180-second return timer'
SH
ln -s ram-voice-watchdog-qa.target "$root/etc/systemd/system/default.target"
rm -- "$root/sbin/init"
ln -s ../usr/lib/systemd/systemd "$root/sbin/init"

if [[ ${3:-} == --field-return ]]; then
    copy_executable /usr/bin/findmnt
    copy_executable /usr/bin/install
    for applet in cat awk grep; do
        ln -s ../../bin/busybox "$root/usr/bin/$applet"
    done
    payload=$(cd -- "$(dirname -- "$0")" && pwd)
    install -D -m 755 "$payload/field-return.sh" "$root/usr/local/libexec/field-return"
    mkdir -p "$root/etc/systemd/system/salami-voice-ram-return.service.d"
    cat > "$root/etc/systemd/system/salami-voice-ram-return.service.d/qa-console.conf" <<'UNIT'
[Service]
StandardOutput=journal+console
UNIT
    cat >> "$root/etc/ram-voice-watchdog-witness.sh" <<'SH'
if [ -x /usr/lib/salami/field-return.sh ]; then
    /usr/bin/systemctl show salami-voice-ram-return.service -p ExecStart --value | grep -Fq '/usr/lib/salami/field-return.sh run'
    /usr/lib/salami/field-return.sh arm
else
    /usr/local/libexec/field-return arm
fi
SH
    mkdir -p "$root/etc/systemd/system/salami-voice-ram-return.timer.d"
    cat > "$root/etc/systemd/system/salami-voice-ram-return.timer.d/qa-clock.conf" <<'UNIT'
[Timer]
OnBootSec=
OnActiveSec=32s
UNIT
    if [[ ${SALAMI_TEST_RETRY_FLOW:-0} == 1 ]]; then
        source "$payload/stage-ims-retry-qa.sh"
    fi
fi

if [[ ${3:-} == --observe-systemd ]]; then
    copy_executable /usr/bin/mount
    ln -s ../../bin/busybox "$root/usr/bin/timeout"
    libexec=$root/usr/local/libexec
    units=$root/etc/systemd/system
    mkdir -p "$libexec" "$units/ram-voice-watchdog-qa.target.wants" \
        "$units/salami-ims-boot-observe.service.d"
    cat > "$libexec/simulated-check-ims" <<'SH'
#!/bin/sh
printf 'IMS_QEMU_PROBE: %s\n' "$*"
SH
    chmod 755 "$libexec/simulated-check-ims"
    aarch64-linux-gnu-gcc -x c -O2 -fPIC -shared -o "$root/usr/lib/libqrtr-qa.so" - <<'C'
#include <stdint.h>
int qrtr_new_server(int fd, uint32_t service, uint16_t version, uint16_t instance)
{
    return (fd == 3 && service == 770 && version == 1 && instance == 0) ? 0 : 1;
}
C
    aarch64-linux-gnu-gcc -x c -O2 -o "$libexec/dcm-publish-qa" -L"$root/usr/lib" - <<'C' -lqrtr-qa
#include <stdint.h>
extern int qrtr_new_server(int fd, uint32_t service, uint16_t version, uint16_t instance);
int main(void) { return qrtr_new_server(3, 770, 1, 0); }
C
    cat > "$units/ModemManager.service" <<'UNIT'
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/mount --bind /usr/local/libexec/simulated-check-ims /usr/lib/salami/check-ims
UNIT
    cat > "$units/81voltd.service" <<'UNIT'
[Unit]
After=ModemManager.service

[Service]
Type=oneshot
ExecStart=/usr/local/libexec/dcm-publish-qa
UNIT
    cat > "$units/salami-ims-boot-observe.service.d/qa-console.conf" <<'UNIT'
[Service]
StandardOutput=journal+console
UNIT
    mkdir -p "$units/81voltd.service.d"
    install -m 644 "$(dirname -- "$0")/../../../config/salami-81voltd.conf" \
        "$units/81voltd.service.d/65-salami.conf"
    install -d "$root/var/lib/rmtfs"
    : > "$root/var/lib/rmtfs/.salami-mobile-ready"
    cat > "$units/81voltd.service.d/95-qa-console.conf" <<'UNIT'
[Service]
StandardOutput=journal+console
StandardError=journal+console
UNIT
    ln -s ../ModemManager.service "$units/ram-voice-watchdog-qa.target.wants/"
    if [[ ${SALAMI_TEST_WAIT_LTE:-0} == 1 ]]; then
        for applet in awk cat seq sleep; do
            ln -s ../../bin/busybox "$root/usr/bin/$applet"
        done
        cat > "$root/usr/bin/mmcli" <<'SH'
#!/bin/sh
set -eu
if [ "$1" = -L ]; then
    printf '%s\n' 'modem-list.length : 1' 'modem-list.value[1] : /org/freedesktop/ModemManager1/Modem/4'
    exit
fi
test "$2" = /org/freedesktop/ModemManager1/Modem/4
count=0
if [ -f /run/qa-modem-queries ]; then read -r count </run/qa-modem-queries; fi
count=$((count + 1))
printf '%s\n' "$count" >/run/qa-modem-queries
case "$count" in
    1|2) state=enabling; registration=idle ;;
    3) state=registered; registration=home ;;
    4) state=connecting; registration=home ;;
    *) state=connected; registration=home ;;
esac
printf '%s\n' 'modem.generic.primary-port : qrtr0' \
    "modem.generic.state : $state" "modem.3gpp.registration-state : $registration"
SH
        chmod 755 "$root/usr/bin/mmcli"
        cat > "$libexec/assert-wait-lte" <<'SH'
#!/bin/sh
test "$(cat /run/qa-modem-queries)" -ge 6
SH
        chmod 755 "$libexec/assert-wait-lte"
        cat >> "$units/81voltd.service.d/95-qa-console.conf" <<'UNIT'
ExecStartPre=/usr/local/libexec/assert-wait-lte
UNIT
        mkdir -p "$units/salami-voice-ram-return.timer.d"
        cat > "$units/salami-voice-ram-return.timer.d/qa-clock.conf" <<'UNIT'
[Timer]
OnBootSec=
OnActiveSec=34s
UNIT
    fi
fi

if [[ ${3:-} == --ims ]]; then
    here=$(cd -- "$(dirname -- "$0")" && pwd)
    archive=salami-ram-ims-timed-payload.tar.gz
    (cd "$here" && sha256sum --check --strict "$archive.sha256")
    for executable in /usr/bin/dash /usr/bin/env /usr/bin/python3.14 /usr/bin/systemd-run /usr/bin/busctl /usr/bin/dbus-daemon \
                      /usr/bin/findmnt /usr/bin/mount /usr/bin/install /usr/bin/sha256sum; do
        copy_executable "$executable"
    done
    ln -sfn ../usr/bin/dash "$root/bin/sh"
    cp -a "$base/usr/lib/python3.14" "$root/usr/lib/"
    ln -s python3.14 "$root/usr/bin/python3"
    copy_file /usr/share/dbus-1/system.conf
    copy_file /usr/share/dbus-1/system.d/org.freedesktop.systemd1.conf
    copy_file /usr/share/dbus-1/system-services/org.freedesktop.systemd1.service
    printf 'messagebus:x:996:996:Message Bus:/nonexistent:/bin/sh\n' >> "$root/etc/passwd"
    printf 'messagebus:x:996:\n' >> "$root/etc/group"
    chmod 755 "$root" "$root/bin" "$root/etc" "$root/usr" "$root/usr/lib"
    chmod 644 "$root/etc/passwd" "$root/etc/group"
    mkdir -p "$root/etc/systemd/system/dbus.service.d"
    cat > "$root/etc/systemd/system/dbus.service.d/qa-console.conf" <<'UNIT'
[Service]
ExecStart=
ExecStart=/usr/bin/dbus-daemon --system --address=systemd: --nofork --nopidfile --systemd-activation
StandardError=journal+console
UNIT
    mkdir -p "$root/var/lib/rmtfs" "$root/usr/local/libexec"
    printf '%s\n' phb110-ubuntu-userdata-20261205T050700Z > "$root/var/lib/rmtfs/.salami-mobile-ready"
    for applet in cat chmod cp dirname grep ln mkdir paste rm rmdir sleep stat tar; do
        ln -s ../../bin/busybox "$root/usr/bin/$applet"
    done
    aarch64-linux-gnu-gcc -x c -Os -s -static -o "$root/usr/bin/rmtfs" - <<'C'
#include <unistd.h>
int main(void) { for (;;) pause(); }
C
    install -m 755 "$here/ram-ims-qa-guest.sh" "$root/usr/local/libexec/"
    install -m 755 "$here/ram-ims-qa-guard.py" "$root/usr/local/libexec/"
    install -m 644 "$here/../mm-ims-dial-trial/mobile-data-qa-protocol.py" "$root/usr/local/libexec/"
    install -m 644 "$here/$archive" "$root/usr/local/libexec/"
    printf '#!/bin/sh\nprintf "18 1 0 0 708\\n"\n' > "$root/usr/bin/qrtr-lookup"
    chmod 755 "$root/usr/bin/qrtr-lookup"
    mkdir -p "$root/etc/systemd/system/rmtfs.service.d"
    ln -s /dev/null "$root/etc/systemd/system/rmtfs.service.d/50-salami-storage.conf"
    cat > "$root/etc/systemd/system/rmtfs.service" <<'UNIT'
[Service]
Type=exec
RuntimeDirectory=salami-cellular-nv
ExecStart=/usr/bin/rmtfs -o /run/salami-cellular-nv -s
UNIT
    cat > "$root/etc/systemd/system/ram-voice-ims-qa.service" <<'UNIT'
[Unit]
Requires=basic.target dbus.service rmtfs.service
After=basic.target dbus.service rmtfs.service salami-voice-ram-return.timer
OnFailure=poweroff.target

[Service]
Type=oneshot
ExecStart=/usr/local/libexec/ram-ims-qa-guest.sh
StandardOutput=tty
StandardError=tty
TTYPath=/dev/console
UNIT
    mkdir -p "$root/etc/systemd/system/ram-voice-watchdog-qa.target.wants"
    ln -s ../ram-voice-ims-qa.service "$root/etc/systemd/system/ram-voice-watchdog-qa.target.wants/"
fi
