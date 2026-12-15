#!/bin/sh
# ExecStartPre for the unmodified 2026-12-14 salami-voice-prepare unit.
# Only overlay the package inputs, then let the normal service verify and load them.
set -eu
dir=/var/lib/salami-voice/session-once
lib=/usr/lib/salami
cd /
[ -d "$dir/armed" ] || exit 0
"$lib/voice/prepare" --check
rmdir "$dir/armed"
sync -f "$dir"
(cd "$dir"; sha256sum -c SHA256SUMS >/dev/null)
sha256sum -c "$dir/base.sha256" >/dev/null
mounts=''
unwind() {
    for dest in $mounts; do umount -n "$dest" || :; done
}
trap unwind EXIT
trap 'exit 1' INT TERM
for item in voice voice-audio voice-handoff/voice-audio; do
    dest=$lib/$item
    mount -n -o bind "$dir/$item" "$dest"
    mounts="$dest $mounts"
    mount -n -o remount,bind,ro "$dest"
done
"$lib/voice/prepare" --check
sha256sum -c "$dir/handoff.sha256" >/dev/null
touch /run/salami-voice-session-once
trap - EXIT INT TERM
echo 'PHB110 voice trial selected for this boot'
