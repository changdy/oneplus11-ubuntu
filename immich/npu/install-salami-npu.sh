#!/usr/bin/env bash
# Self-contained installer for the PHB110 Hexagon v73 CDSP + glibc FastRPC runtime service.
# Stages verified COS15 831 firmware, FastRPC Root PD listener, deps (incl. libatomic.so.1),
# matching QNN v73 Skel, systemd unit, Compose template, and QNN NCHW hook.
# Resolves sibling files relative to this script's directory (immich/npu/).
set -euo pipefail
umask 022

[[ $EUID == 0 && $# -ge 1 ]] || {
    echo "Usage: sudo bash $0 STAGED_HTP_DIR [QNN_SKEL_SO]" >&2
    exit 2
}

STAGED=$(realpath -e -- "$1")
QNN_SKEL=${2:-}
SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
DST=/usr/lib/salami-npu

tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami || {
    echo "Refusing to install: not a OnePlus 11 (salami)" >&2
    exit 1
}

[[ -f $STAGED/cdsp-firmware/CDSP-SHA256SUMS ]] || { echo "Missing cdsp-firmware/CDSP-SHA256SUMS" >&2; exit 1; }
[[ -x $STAGED/fastrpc-rootpd/cdsprpcd ]] || { echo "Missing fastrpc-rootpd/cdsprpcd" >&2; exit 1; }
[[ -d $STAGED/deps ]] || { echo "Missing deps/" >&2; exit 1; }

# Verify firmware manifest & files before copying
[[ $(sha256sum < "$STAGED/cdsp-firmware/CDSP-SHA256SUMS") == '11c24f83d6fe2d991f5481ec53c041cd292a66df921eaf4cec9f85b9b96ae672  -' ]] || {
    echo "CDSP firmware manifest SHA-256 mismatch" >&2
    exit 1
}
(cd "$STAGED/cdsp-firmware" && sha256sum -c --strict --quiet CDSP-SHA256SUMS)

rm -rf "$DST.new"
mkdir -p "$DST.new"/{cdsp-firmware,fastrpc-rootpd,deps,hexagon,hook}

cp -a "$STAGED/cdsp-firmware/." "$DST.new/cdsp-firmware/"
cp -a "$STAGED/fastrpc-rootpd/." "$DST.new/fastrpc-rootpd/"
cp -a "$STAGED/deps/." "$DST.new/deps/"

# Always bundle host libatomic.so.1 so QNN HTP profiling and backends work cleanly in containers
if [[ -f /usr/lib/aarch64-linux-gnu/libatomic.so.1.2.0 ]]; then
    install -m 644 /usr/lib/aarch64-linux-gnu/libatomic.so.1.2.0 "$DST.new/deps/libatomic.so.1"
elif [[ -f /usr/lib/aarch64-linux-gnu/libatomic.so.1 ]]; then
    cp -L /usr/lib/aarch64-linux-gnu/libatomic.so.1 "$DST.new/deps/libatomic.so.1"
fi

# Extract matching libQnnHtpV73Skel.so from immich-machine-learning:qnn if not provided
if [[ -n $QNN_SKEL ]]; then
    install -m 644 "$QNN_SKEL" "$DST.new/hexagon/libQnnHtpV73Skel.so"
elif command -v docker >/dev/null && docker image inspect immich-machine-learning:qnn >/dev/null 2>&1; then
    cid=$(docker create --network none immich-machine-learning:qnn)
    trap 'docker rm -f "$cid" >/dev/null 2>&1 || true' EXIT
    docker cp "$cid:/opt/venv/lib/python3.13/site-packages/onnxruntime_qnn/libQnnHtpV73Skel.so" "$DST.new/hexagon/libQnnHtpV73Skel.so"
    docker rm "$cid" >/dev/null
    trap - EXIT
else
    echo "Provide QNN_SKEL_SO or load immich-machine-learning:qnn image" >&2
    exit 1
fi
if [[ -f $STAGED/2.53.0.261127/hexagon/libqnnhtpv73.cat ]]; then
    install -m 644 "$STAGED/2.53.0.261127/hexagon/libqnnhtpv73.cat" "$DST.new/hexagon/libqnnhtpv73.cat"
elif [[ -f $STAGED/hexagon/libqnnhtpv73.cat ]]; then
    install -m 644 "$STAGED/hexagon/libqnnhtpv73.cat" "$DST.new/hexagon/libqnnhtpv73.cat"
fi

install -m 755 "$SCRIPT_DIR/salami-cdsp-npu.sh" "$DST.new/salami-cdsp-npu.sh"
install -m 644 "$SCRIPT_DIR/salami_qnn_hook.py" "$DST.new/hook/salami_qnn_hook.py"
install -m 644 "$SCRIPT_DIR/sitecustomize.py" "$DST.new/hook/sitecustomize.py"
install -m 644 "$SCRIPT_DIR/docker-compose.immich-ml-npu.yml" "$DST.new/docker-compose.immich-ml-npu.yml"

chmod -R a+rX "$DST.new"
chmod 755 "$DST.new/salami-cdsp-npu.sh" "$DST.new/fastrpc-rootpd/cdsprpcd"

rm -rf "$DST.old"
[[ -d $DST ]] && mv "$DST" "$DST.old"
mv "$DST.new" "$DST"
rm -rf "$DST.old"

install -m 644 "$SCRIPT_DIR/salami-cdsp-npu.service" /etc/systemd/system/salami-cdsp-npu.service
systemctl daemon-reload
echo "INSTALLED_SALAMI_NPU=$DST"
sha256sum "$DST/hexagon/libQnnHtpV73Skel.so"
