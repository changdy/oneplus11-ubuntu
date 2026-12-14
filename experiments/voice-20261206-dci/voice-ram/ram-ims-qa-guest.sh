#!/bin/sh
set -eu
qa=/run/salami-dial-qa
source=$qa/payload
runtime=/run/salami-ims-dial-payload
trial=$runtime/ims-mobile-data-trial
pending=/run/salami-ims-mobile-data/restore-needed
state=$qa/ims-data-state
changes=$qa/ims-data-changes
restore=salami-ims-mobile-data-restore.service

mkdir -m 700 -p "$source"
tar -xzf /usr/local/libexec/salami-ram-ims-timed-payload.tar.gz -C "$source"
if "$source/install-dial-payload.sh" > "$qa/refusal" 2>&1; then
    exit 1
fi
cat "$qa/refusal"
grep -qF 'The Salami device tree is required' "$qa/refusal"
test ! -e "$runtime"
systemctl start rmtfs.service
systemctl show --property=ActiveState,SubState,MainPID,Result rmtfs.service
if ! systemctl is-active --quiet rmtfs.service; then
    systemctl status --no-pager rmtfs.service
    exit 1
fi

# Keep the mount, systemd and NV checks from the shipped guard. Substitute only the board and UFS check.
cp "$source/verify-ram-voice" "$qa/verify-ram-voice.verified"
cp /usr/local/libexec/ram-ims-qa-guard.py "$source/verify-ram-voice"
(cd "$source"; sha256sum ModemManager check-ims voice-audio ims-dial-trial ims-mobile-data-trial \
    install-dial-payload.sh verify-ram-voice > PAYLOAD-SHA256SUMS)
"$source/install-dial-payload.sh"
test "$(stat -c %a "$runtime")" = 700
cp "$runtime/check-ims" "$qa/check-ims.verified"
mount --bind /usr/local/libexec/mobile-data-qa-protocol.py "$runtime/check-ims"

printf 0 > "$state"
if "$trial" start --seconds 180 > "$qa/too-late" 2>&1; then
    exit 1
fi
cat "$qa/too-late"
grep -qF 'Trial needs 200s before reboot' "$qa/too-late"
test ! -e "$changes"
test ! -e "$pending"

"$trial" start
test "$(cat "$state")" = 1
test -f "$pending"
systemctl is-active --quiet "$restore"
echo 'VOICE_RAM_IMS_QEMU: readback verified with independent recovery active'
for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if test ! -e "$pending"; then break; fi
    sleep 2
done
test ! -e "$pending"
test "$(cat "$state")" = 0
test "$(paste -sd, "$changes")" = 1,0
echo 'VOICE_RAM_IMS_QEMU: automatic recovery restored the original disabled state'
