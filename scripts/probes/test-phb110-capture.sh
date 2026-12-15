#!/usr/bin/env bash
# Linux offline test. Never invoke the device discovery or capture /.
set -euo pipefail
umask 077
[[ $EUID == 0 ]] || { echo 'Private test mounts require Linux root.' >&2; exit 2; }
repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
fixtures=${PHB110_FIXTURES:-$repo/build}/regression-20261212/pair-mdss-1/reference
scratch=$(mktemp -d /tmp/salami-capture-test.XXXXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
# Run the same mount, validation, exclusion and streaming commands as the phone.
sed -n "/<<'CAPTURE'$/,/^CAPTURE$/ { /<<'CAPTURE'$/d; /^CAPTURE$/d; p; }" \
    "$repo/scripts/capture-userdata-root.sh" > "$scratch/capture"
test -s "$scratch/capture"
unshare --mount --propagation private bash -euo pipefail -s -- "$scratch" "$fixtures" <<'TEST'
cd "$1"
mount -t tmpfs tmpfs /run
mkdir /run/salami-boot-modules
touch /run/salami-voice-ready
drivers=usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers
voice=usr/lib/salami/voice
files=("$drivers/gpu/drm/msm/msm.ko" "$drivers/media/platform/qcom/iris/qcom-iris.ko"
       usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin
       "$drivers/../sound/soc/qcom/qdsp6/"{snd-q6apm,q6apm-dai,q6apm-lpass-dais,q6prm}.ko)
mkdir -p disk/"$voice" disk/run restored
printf 'runtime\n' >disk/run/excluded
printf 'same filesystem override\n' >replacement
printf 'tmpfs override\n' >/run/replacement
for file in "${files[@]}"; do
    mkdir -p "disk/$(dirname "$file")"
    printf 'original %s\n' "$file" >"disk/$file"
done
cp "$2/msm.ko" "disk/${files[0]}"
cp "$2/qcom-iris.ko" "disk/${files[1]}"
(cd disk && sha256sum "${files[@]}") >originals
{
    printf '%064d  sys/kernel/notes\n' 0
    tail -n +3 originals
} >"disk/$voice/stock.sha256"
for i in "${!files[@]}"; do
    source=replacement
    if (( i % 2 )); then source=/run/replacement; fi
    mount --bind "$source" "disk/${files[i]}"
    mount -o remount,bind,ro "disk/${files[i]}"
done
capture() {
    unshare --mount --propagation private bash -euo pipefail capture "$PWD/disk"
}
capture | tar -I zstd -xf - -C restored
(cd restored && sha256sum --quiet --strict -c ../originals)
test ! -e restored/run/excluded
for file in "${files[@]}"; do
    mountpoint -q "disk/$file"
    grep -q 'override' "disk/$file"
done
echo 'PASS all seven originals restored, live mounts unchanged, runtime files excluded'
for i in 2 0; do
    umount "disk/${files[i]}"
    printf 'wrong\n' >"disk/${files[i]}"
    if capture >unexpected 2>failure; then exit 1; fi
    test ! -s unexpected
    grep -Fq "${files[i]}: FAILED" failure
    echo "PASS rejected damaged original before output ($i)"
done
test -z "$(find /run -name 'salami-backup.*' -print -quit)"
TEST
