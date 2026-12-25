#!/usr/bin/env bash
# Build Ubuntu 26.04 ARM64 libcamera 0.7.0-1ubuntu2+salamiN packages in a clean overlay chroot.
set -euo pipefail

REPO=$(cd "$(dirname "$0")/../.." && pwd)
BASE_CHROOT=${BASE_CHROOT:-/opt/salami-build/ffmpeg-iris-20261224/chroot}
DEPS_LAYER=${DEPS_LAYER:-/opt/salami-build/libcamera-salami-20261225/upper}
SRC_DIR=${SRC_DIR:-/opt/salami-build/libcamera-salami-20261225/src/libcamera-0.7.0}
SALAMI_SUFFIX=${SALAMI_SUFFIX:-+salami2}
WORK=${WORK:-/opt/salami-build/libcamera-salami-20261225-af}
OUT=${OUT:-$REPO/build/libcamera-salami-20261225-af}
JOBS=${JOBS:-$(nproc)}

[[ $EUID == 0 ]] || { echo "Run as root in WSL SalamiBuild-Ubuntu" >&2; exit 2; }
[[ -d $BASE_CHROOT && -d $SRC_DIR ]] || { echo "Missing base chroot or unpacked source" >&2; exit 2; }

LOWERDIR="$BASE_CHROOT"
if [[ -n $DEPS_LAYER && -d $DEPS_LAYER ]]; then
    LOWERDIR="$DEPS_LAYER:$BASE_CHROOT"
fi

rm -rf "$WORK/upper" "$WORK/work" "$WORK/chroot"
mkdir -p "$WORK"/{upper,work,chroot,out} "$OUT"

unshare --mount --propagation private bash -euo pipefail -s -- "$REPO" "$LOWERDIR" "$SRC_DIR" "$SALAMI_SUFFIX" "$WORK" "$JOBS" <<'EOF'
repo=$1 lowerdir=$2 srcdir=$3 suffix=$4 work=$5 jobs=$6
mount -t overlay overlay -o "lowerdir=$lowerdir,upperdir=$work/upper,workdir=$work/work" "$work/chroot"
mount --bind /dev "$work/chroot/dev"
mount -t proc proc "$work/chroot/proc"
mount -t sysfs sysfs "$work/chroot/sys"
rm -f "$work/chroot/etc/resolv.conf"
cp /etc/resolv.conf "$work/chroot/etc/resolv.conf"

src="$work/chroot/build-work/libcamera-0.7.0"
rm -rf "$work/chroot/build-work"
mkdir -p "$work/chroot/build-work"
cp -a "$srcdir" "$src"

for p in "$repo/patches/libcamera/"*.patch; do
    echo "Applying $(basename "$p")..."
    patch -d "$src" -p1 < "$p"
done

# Append changelog entry
python3 - "$src/debian/changelog" "$suffix" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
suffix = sys.argv[2]
entry = f"""libcamera (0.7.0-1ubuntu2{suffix}) resolute; urgency=medium

  * PHB110 (OnePlus 11) camera calibration + Simple IPA autofocus:
    - Add CameraSensorProperties (unitCellSize, sensorDelays) for imx890,
      imx581, imx709, and s5k3p9.
    - Add CameraSensorHelper classes with verified 10-bit black level (64)
      and hardware analogue gain curves for all four sensors.
    - Add Simple IPA tuning YAMLs (BlackLevel, Awb, baseline neutral-preserving
      D65 Ccm, Adjust, Agc, and rear-camera Af) for PHB110.
    - Add SwIspStats contrast metric, soft.mojom lens plumbing, and Simple IPA
      CDAF/manual-focus Af algorithm controlling V4L2_CID_FOCUS_ABSOLUTE.

 -- OnePlus 11 Ubuntu Port <salami@localhost>  Fri, 25 Dec 2026 08:35:00 +0800

"""
p.write_text(entry + p.read_text(encoding="utf-8"), encoding="utf-8")
PY

# Disable optional Qt/Python/Test/Doc targets while keeping full libcamera, Simple IPA, GPU SoftISP & GStreamer plugin
python3 - "$src/debian/rules" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
txt = txt.replace("-Dpycamera=enabled", "-Dpycamera=disabled")
txt = txt.replace("-Dqcam=$(QCAM)", "-Dqcam=disabled")
txt = txt.replace("-Dtest=true", "-Dtest=false")
p.write_text(txt, encoding="utf-8")
PY

echo "=== BUILDING libcamera 0.7.0-1ubuntu2${suffix} (ARM64) ==="
chroot "$work/chroot" bash -euo pipefail -c "
  cd /build-work/libcamera-0.7.0
  DEB_BUILD_OPTIONS='nocheck nodoc parallel=$jobs' \
  DEB_BUILD_PROFILES='pkg.libcamera.noqt pkg.libcamera.nopython nodoc nocheck' \
  dpkg-buildpackage -b -uc -us -d --rules-target='binary -Npython3-libcamera -Nlibcamera-doc' || {
    export DEB_BUILD_OPTIONS='nocheck nodoc parallel=$jobs'
    export DEB_BUILD_PROFILES='pkg.libcamera.noqt pkg.libcamera.nopython nodoc nocheck'
    dh_install -Npython3-libcamera -Nlibcamera-doc -X/.doctrees/
    dh_installdocs -Npython3-libcamera -Nlibcamera-doc
    dh_installchangelogs -Npython3-libcamera -Nlibcamera-doc
    dh_installman -Npython3-libcamera -Nlibcamera-doc
    dh_link -Npython3-libcamera -Nlibcamera-doc
    dh_strip_nondeterminism -Npython3-libcamera -Nlibcamera-doc
    dh_compress -Npython3-libcamera -Nlibcamera-doc
    dh_fixperms -Npython3-libcamera -Nlibcamera-doc
    find debian/ -name 'v4l2-compat.so' -exec chmod -x '{}' \;
    dh_strip -a -Npython3-libcamera
    MESON_INSTALL_DESTDIR_PREFIX=. ./src/ipa/ipa-sign-install.sh \
      ./obj-aarch64-linux-gnu/src/ipa-priv-key.pem \
      debian/libcamera-ipa/usr/lib/aarch64-linux-gnu/libcamera/ipa/ipa_*.so
    for IPA_MOD in debian/libcamera-ipa/usr/lib/*/libcamera/ipa/ipa_*.so; do
      echo \"Verifying signature of \${IPA_MOD}\"
      ./obj-aarch64-linux-gnu/src/apps/ipa-verify/ipa_verify \"\${IPA_MOD}\"
    done
    dh_makeshlibs -a -Npython3-libcamera
    dh_shlibdeps -a -Npython3-libcamera
    dh_installdeb -a -Npython3-libcamera
    dh_gencontrol -a -Npython3-libcamera
    dh_md5sums -a -Npython3-libcamera
    dh_builddeb -a -Npython3-libcamera
  }
" | tee "$work/out/build.log"

rm -f "$work/out/"*.deb "$work/out/SHA256SUMS"
cp -a "$work/chroot/build-work/"*.deb "$work/out/"
(cd "$work/out" && sha256sum *.deb > SHA256SUMS)

echo "=== OFFLINE PACKAGE & SIGNATURE CHECK ==="
grep -E 'SoftISP (support|GPU acceleration)' "$work/out/build.log" || true
grep -E 'Verifying signature.*ipa_soft_simple' "$work/out/build.log" -A 2 || true
dpkg-deb -c "$work/out/libcamera-ipa_0.7.0-1ubuntu2${suffix}_arm64.deb" | grep -E 'ipa/simple/|ipa_soft_simple'
ls -lh "$work/out/"*.deb
EOF

cp -a "$WORK/out/"*.deb "$WORK/out/SHA256SUMS" "$WORK/out/build.log" "$OUT/"
echo "ARCHIVED_TO=$OUT"
ls -lh "$OUT/"
