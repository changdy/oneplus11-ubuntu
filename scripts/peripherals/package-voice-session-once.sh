#!/usr/bin/env bash
# Assemble an offline, one-boot trial for the exact installed base and handoff pair.
set -euo pipefail
umask 022
[[ $# == 3 ]] || { echo "Usage: $0 VOICE_DEB HANDOFF_DEB NEW_OUTPUT" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
out=$(realpath -m "$3")
mkdir -m 0700 "$out"
case ${SALAMI_VOICE_NEXT:-0} in
    0) slot=session-once ;;
    1) slot=session-next ;;
    2) slot=session-rates ;;
    3) slot=session-mode ;;
    *) echo 'Set SALAMI_VOICE_NEXT to 0, 1, 2 or 3.' >&2; exit 2 ;;
esac
dir=$out/$slot
mkdir -m 0700 "$dir"
version=$(dpkg-deb -f "$1" Version)
case "$version" in
    1.0+phb110.20261214+vcpm1) ;;
    1.0+phb110.20261214+vcpm1+txsrc[123]|1.0+phb110.20261214+vcpm1+drift1|\
    1.0+phb110.20261214+vcpm1+txsrc3+drift1)
        [[ ${SALAMI_VOICE_DIRECT_ENCODER:-0} == 0 ]] || { echo 'Run one experiment at a time.' >&2; exit 2; } ;;
    *) echo 'Unexpected voice trial version.' >&2; exit 2 ;;
esac
for file in "$1" "$2"; do
    [[ $(dpkg-deb -f "$file" Architecture) == arm64 ]]
    [[ $(dpkg-deb -f "$file" Version) == "$version" ]]
done
[[ $(dpkg-deb -f "$1" Package) == salami-voice ]]
[[ $(dpkg-deb -f "$2" Package) == salami-voice-handoff ]]
dpkg-deb -x "$1" "$out/root"
dpkg-deb -x "$2" "$out/root"
lib=$out/root/usr/lib/salami
(cd "$out/root"; sha256sum -c usr/lib/salami/voice/files.sha256 >/dev/null)
if [[ $version == *+txsrc3 || $version == *+txsrc3+drift1 ]]; then
    (cd "$lib/voice"; echo '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7  salamisnd-tplg.bin' | sha256sum -c -)
elif [[ $version == *+txsrc[12] ]]; then
    (cd "$lib/voice"; echo '27240a538f10964e08ad876964185ceb5436f90d34a764d3b0e0520e94e08dc7  salamisnd-tplg.bin' | sha256sum -c -)
elif [[ $version == *+drift1 ]]; then
    (cd "$lib/voice"; echo 'd102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9  salamisnd-tplg.bin' | sha256sum -c -)
fi
cmp "$lib/voice-audio" "$lib/voice-handoff/voice-audio"
cmp "$repo/config/salami-voice-handoff.conf" "$out/root/usr/lib/systemd/system/salami-voice-router.service.d/20-handoff.conf"
# Only the staged copy changes. Keep the installed files and both DEBs intact.
stage_topology() {
    local script=$1 filename=$2 old=$3 new=$4 top=$lib/voice/salamisnd-tplg.bin
    python3 -B "$repo/scripts/peripherals/$script" "$top" "$out/$filename"
    (cd "$out"; printf '%s  %s\n' "$new" "$filename" | sha256sum -c -)
    install -m 0644 "$out/$filename" "$top"
    (cd "$out/root"
     mounted=usr/lib/salami/voice/mounted.sha256
     files=usr/lib/salami/voice/files.sha256
     sed -i "s/^$old  /$new  /" "$mounted"
     grep -Fx "$new  usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin" "$mounted"
     find usr -type f ! -name files.sha256 -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > "$files"
     sha256sum -c "$files" >/dev/null)
}
case ${SALAMI_VOICE_DIRECT_ENCODER:-0}:${SALAMI_VOICE_TX_MODE:-0} in
    0:0) ;;
    1:0)
        stage_topology phb110-voice-direct-encoder.py direct.bin \
            d102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9 \
            0259946a4e25567ecf588ac86f5d4d8e22d7bb32c505a45ed12a9274af862de5 ;;
    0:1)
        [[ $version == *+txsrc3 ]] || { echo 'TX mode requires txsrc3 alone.' >&2; exit 2; }
        stage_topology phb110-voice-tx-mode.py mode.bin \
            53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7 \
            032bc4be3e34d5546aee6b773847c412d5b332fd9fb1bc3c85877de4098d9adb ;;
    *) echo 'Set only one of SALAMI_VOICE_DIRECT_ENCODER and SALAMI_VOICE_TX_MODE to 1.' >&2; exit 2 ;;
esac
cp -a "$lib"/{voice,voice-audio,voice-handoff} "$dir/"
install -m 0644 "$repo/scripts/peripherals/try-phb110-voice-session.sh" "$dir/try-once"
install -m 0644 "$repo/config/salami-voice-session-once.conf" "$out/90-session-once.conf"
if [[ $slot != session-once ]]; then
    # Never replace files currently bound from an earlier trial. Keep the
    # /run marker and the installed service's pending guard shared.
    sed -i "s|/var/lib/salami-voice/session-once|/var/lib/salami-voice/$slot|g" \
        "$dir/try-once" "$out/90-session-once.conf"
    grep -Fxq "dir=/var/lib/salami-voice/$slot" "$dir/try-once"
    grep -Fxq "ExecStartPre=/bin/sh /var/lib/salami-voice/$slot/try-once" "$out/90-session-once.conf"
fi
cat > "$dir/base.sha256" <<'EOF'
145c65aa132ce69854f5534801ddeca2ea5b698e98e54b3e7683b9ba4458bae6  usr/lib/salami/voice/files.sha256
b5538b4456dfda26da744111c7f7337f27426ac5a2f45a378811dd4d0de64ec9  usr/lib/salami/voice-handoff/voice-audio
2ac885b04f45121c695a914cf988ee5ba73dfbb4109f46b6021191a7c71eb960  usr/lib/systemd/system/salami-voice-router.service.d/20-handoff.conf
EOF
(cd "$out/root"; sha256sum usr/lib/salami/voice-handoff/voice-audio) > "$dir/handoff.sha256"
(cd "$dir"; find . -type f ! -name SHA256SUMS -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
# The archive is inert. Arm only after explicit approval and device checks.
(cd "$out"; tar --owner=0 --group=0 -czf session-once.tar.gz "$slot" 90-session-once.conf
 sha256sum session-once.tar.gz 90-session-once.conf "$slot/SHA256SUMS" > SHA256SUMS)
