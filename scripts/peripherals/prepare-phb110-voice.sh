#!/bin/sh
# Only bind over the original files for the lifetime of this boot.
set -eu
pkg=/usr/lib/salami/voice
pending=/var/lib/salami-voice/pending
release=7.3.5-salami-phosh-adsp-rpmh-trial
mods=/usr/lib/modules/$release/kernel/sound/soc/qcom/qdsp6
top=/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin
test "$(uname -r)" = "$release"
test "$(cat /etc/salami-userdata-build)" = phb110-ubuntu-userdata-20261205T050700Z
cd /
case ${1:-} in
    --check-pcms)
        test -f /run/salami-voice-ready
        # The audio DSP can appear after the cellular modem.
        n=0
        until grep -q 'MultiMedia5 Playback' /proc/asound/pcm 2>/dev/null &&
              grep -q 'MultiMedia6 Capture' /proc/asound/pcm 2>/dev/null; do
            n=$((n+1))
            test "$n" -le 60
            sleep 1
        done
        exit 0 ;;
    --confirm)
        test -f /run/salami-voice-ready
        if [ -d "$pending" ]; then rmdir "$pending"; fi
        exit 0 ;;
    ''|--check) ;;
    *) exit 2 ;;
esac
test ! -e /run/salami-userdata-trial/boot-id
test ! -e /run/salami-voice-ram/boot-id
test ! -e /etc/salami-voice-disabled
test ! -e "$pending"
test ! -e /run/salami-voice-ready
sha256sum -c "$pkg/stock.sha256" >/dev/null
sha256sum -c "$pkg/files.sha256" >/dev/null
if [ "${1:-}" = --check ]; then exit 0; fi
for mod in snd_q6apm q6apm_dai q6apm_lpass_dais q6prm; do
    test ! -d "/sys/module/$mod"
done
# A reset before PCM discovery leaves this directory in place, so the
# following boot keeps the original sound stack and skips the router.
mkdir "$pending"
sync -f "$pending"
mounted=''
unwind() {
    for item in $mounted; do umount -n "$item" || :; done
}
trap unwind EXIT
trap 'exit 1' INT TERM
bind_file() {
    mount -n -o bind "$pkg/${1##*/}" "$1"
    mounted="$1 $mounted"
    mount -n -o remount,bind,ro "$1"
}
for name in snd-q6apm q6apm-dai q6apm-lpass-dais q6prm; do
    bind_file "$mods/$name.ko"
done
bind_file "$top"
sha256sum -c "$pkg/mounted.sha256" >/dev/null
touch /run/salami-voice-ready
trap - EXIT INT TERM
echo 'Salami voice drivers and topology verified'
