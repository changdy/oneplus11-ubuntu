#!/usr/bin/env bash
# QEMU only. Pass the output as SALAMI_QEMU_VOICE_RATES to test-phb110-voice-boot.py.
set -euo pipefail
[[ $# == 3 || $# == 4 ]] || { echo "Usage: $0 BASE TXSRC3_TOPOLOGY NEW_OUTPUT [MATCHING_QDSP6]" >&2; exit 2; }
base=$(realpath -e "$1")
out=$(realpath -m "$3")
src=$(cd "$(dirname "$0")" && pwd)
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
[[ $out != "$base"* && $out != "$work"* && $out != *[[:space:]]* ]]
mkdir -m 700 "$out"
cp "$src/test-phb110-voice-rates.c" "$out/"
python3 -B - "$src" "$2" "$out" <<'PY'
from pathlib import Path
import runpy, sys
source, topology, out = map(Path, sys.argv[1:])
test = runpy.run_path(str(source / '../peripherals/phb110-voice-test-source.py'))
tones = runpy.run_path(str(source / 'phb110-uplink-tones.py'))
data = topology.read_bytes()
if test['sha256'](data).hexdigest() not in (tones['TOPOLOGY'], tones['TX_MODE']):
    sys.exit('Wrong PCM 3 topology')
pcm, = [p for h, p in test['blocks'](data) if (h[3], h[7]) == (7, 3)]
(out / 'test-pcm.inc').write_text(','.join(map(str, pcm)) + '\n')
PY
echo 'obj-m += test-phb110-voice-rates.o' > "$out/Makefile"
inputs=(rates.ko test-pcm.inc test-phb110-voice-rates.c Makefile)
if [[ $# == 4 ]]; then
    mkdir "$out/qdsp6"
    cp "$base/work/kernel/sound/soc/qcom/common.h" "$out/"
    cp "$4"/{audioreach,q6apm}.h "$out/qdsp6/"
    cp "$src/test-phb110-voice-graph.h" "$out/"
    python3 -B "$src/test-phb110-voice-graph.py" generate "$2" > "$out/graph.inc"
    echo 'ccflags-y += -DCHECK_TX_GRAPH' >> "$out/Makefile"
    inputs+=(graph.inc test-phb110-voice-graph.h common.h qdsp6/{audioreach,q6apm}.h)
fi
unshare --mount --propagation private bash -eu -s -- "$base" "$work" "$out" <<'BUILD'
mount --bind "$1/work" "$2"
mount -o remount,bind,ro "$2"
make -C "$2/kernel" O="$2/kernel-build" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    LOCALVERSION= M="$3" W=1 modules
BUILD
aarch64-linux-gnu-strip --strip-debug -o "$out/rates.ko" "$out/test-phb110-voice-rates.ko"
(cd "$out" && sha256sum "${inputs[@]}" > SHA256SUMS)
