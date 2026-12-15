#!/bin/sh
# Run as a separate BusyBox process just before moving /run into the new root.
# The linked DTB supplies two digests. Never derive an allow-list from the
# currently running kernel. A missing or different pair must not be mounted.
set -eu
umask 077
export LC_ALL=C
dir=/run/salami-usb-voice
base=/newroot/usr/lib/salami
property=/sys/firmware/devicetree/base/oneplus,salami-voice-pair
mounted=''
cleanup() {
    failed=0
    for item in $mounted; do
        umount "$base/$item" || failed=1
    done
    [ "$failed" = 0 ] || exit 42
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ -f "$property" ] || exit 1
[ "$(wc -c < "$property")" = 130 ] || exit 1
pair=$(tr -d '\000' < "$property")
kernel=${pair% *}
files=${pair#* }
[ "${#kernel}" = 64 ] && [ "${#files}" = 64 ] || exit 1
case "$kernel$files" in *[!0-9a-f]*) exit 1 ;; esac
printf '%s  /sys/kernel/notes\n' "$kernel" | sha256sum -c - >/dev/null
for marker in /newroot/etc/salami-voice-disabled /newroot/var/lib/salami-voice/pending \
              /newroot/var/lib/salami-voice/session-*/armed \
              /run/salami-userdata-trial/boot-id /run/salami-voice-ram/boot-id; do
    [ ! -e "$marker" ] && [ ! -L "$marker" ] || exit 1
done
mkdir "$dir"
cd "$dir"
tar -xf /etc/usb-voice.tar
# Verify the installed base, handoff and uplink files before hiding anything.
(cd /newroot; sha256sum -c "$dir/installed.sha256" >/dev/null)
for item in voice voice-monitor voice-audio voice-handoff voice-uplink; do
    [ "$(readlink -f "$base/$item")" = "$base/$item" ] || exit 1
    [ ! -L "$base/$item" ] || exit 1
done

# Only the final kernel digest and its dependent checksum are filled in here.
# The expected checksum of the resulting tree was computed off-device.
sed -i "s/@KERNEL@/$kernel/g" voice/stock.sha256 voice-uplink/uplink.py
stock=$(sha256sum voice/stock.sha256)
sed -i "s/@STOCK@/${stock%% *}/g" voice/files.sha256
while IFS= read -r path; do
    sha256sum "$path" || exit 1
done < paths > runtime.sha256
printf '%s  runtime.sha256\n' "$files" | sha256sum -c - >/dev/null
# sys/kernel/notes was checked above. Verify every backing file on userdata.
grep -v '  sys/kernel/notes$' voice/stock.sha256 > backing.sha256
(cd /newroot; sha256sum -c "$dir/backing.sha256" >/dev/null)
for item in voice-monitor voice-audio voice-handoff voice-uplink voice; do
    mount -o bind "$dir/$item" "$base/$item"
    mounted="$item $mounted"
    mount -o remount,bind,ro "$dir/$item" "$base/$item"
    grep -Fq " $base/$item tmpfs ro," /proc/mounts
done
(cd "$base"; sha256sum -c "$dir/runtime.sha256" >/dev/null)
(cd /newroot; sha256sum -c "$base/voice/files.sha256" >/dev/null)
printf '%s\n' "$pair" > active
trap - EXIT HUP INT TERM
