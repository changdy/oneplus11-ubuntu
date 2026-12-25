#!/usr/bin/env bash
# Build persistent built-in PHB110 unified boot image combining:
# - split1 IRQ split (apps_rsc->CPU1, ufshcd->CPU2) & writable userdata
# - all 4 cameras + 3 VCMs with CCI switch-reset & camss unwind fixes (split-cam1)
# - server-8 kernel features (CFS_BANDWIDTH, CIFS, WIREGUARD, ZRAM, BLK_DEV_THROTTLING, multi-table routing)
# - native kernel NFSv4 server (NFSD, NFSD_V4)
# - AppArmor LSM enforcing support
# - Bluetooth RFCOMM/TTY, UHID, dm-crypt, XFS
# - Dec 24 audio-fix voice modules (SPF-ready + graph-close order) paired directly in voice bundle
# - Rebuilt Hall-slider out-of-tree modules & 4-row boards table (unified, split-cam1, split1, k2)
# NO trial timer, NO overlay, NO server.tar, NO salami-trial-reset.
# Never flashes or connects to the phone.
set -euo pipefail
umask 077

if [[ $EUID != 0 || $# != 9 ]]; then
    echo "Usage: $0 BASE GUARD USB VOICE_INPUTS VOICE_DEBS SPLIT1 SPLIT_CAM1 K2 ODM_DIR" >&2
    exit 2
fi

repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
usb=$(realpath -e "$3")
voice=$(realpath -e "$4")
archive=$(realpath -e "$5")
split1=$(realpath -e "$6")
split_cam1=$(realpath -e "$7")
k2=$(realpath -e "$8")
odm=$(realpath -e "$9")
out=$(realpath -m "${OUT_DIR:?set OUT_DIR to a new output directory}")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
release=7.3.5-salami-phosh-adsp-rpmh-trial

for p in "$repo" "$base" "$guard" "$usb" "$voice" "$archive" "$split1" "$split_cam1" "$k2" "$odm" "$out"; do
    [[ $p != "$work"* && $p != /tmp/* && $p != *[,:[:space:]]* ]]
done
for p in "$base" "$guard" "$usb" "$voice" "$archive" "$split1" "$split_cam1" "$k2" "$odm"; do
    [[ $out != "$p"* ]]
done
[[ ! -e $out ]] || { echo "Output already exists: $out" >&2; exit 2; }

cd "$repo"
export LC_ALL=C TZ=Asia/Shanghai PYTHONDONTWRITEBYTECODE=1 SOURCE_DATE_EPOCH=1797292800
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-

(cd "$guard"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$usb"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$voice"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$archive"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$split1"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$split_cam1"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$k2"; sha256sum --strict --quiet -c SHA256SUMS)
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$usb/guard-trial/kernel.config"

for frag in docker-netfilter phosh-server phosh-nfs phosh-apparmor phosh-unified-extras phosh-watchdog; do
    test -s "$repo/config/$frag.config"
done

mkdir -p "$out"/{m1/{view/{kernel,kernel-build,initramfs},modules,aux-build,vcm-build,tmp},e1/{view/{kernel,kernel-build,initramfs},src,voice,tmp},k1/{tmp,view/{kernel,kernel-build,initramfs},modules,cam-check,full-guard},hall-view/{kernel,kernel-build,initramfs},hall-dt-check,audio-fix-unified}

# Record inputs digest
sha256sum \
    scripts/peripherals/build-phb110-unified.sh \
    config/{docker-netfilter,phosh-server,phosh-nfs,phosh-apparmor,phosh-unified-extras,phosh-watchdog}.config \
    config/{salami-camera-trial,salami-camera-aux}.dtsi \
    patches/{salami-mm-history,salami-mdss-checked-resume,salami-msm-checked-commit}.patch \
    patches/{phb110-camera-perf,salami-imx890-power-up,phb110-imx890-cphy,phb110-imx890-salami-tables,phb110-imx890-salami-mode,phb110-imx890-rx,phb110-imx890-rdi,phb110-imx890-rup,phb110-imx890-stream,phb110-imx890-stop,phb110-camera-aux,phb110-camera-latency,phb110-camss-unwind,phb110-cci-fix}.patch \
    patches/{salami-voice-audioreach,salami-voice-tx-logging,salami-voice-graph-guard,salami-voice-cal-guard,salami-voice-graph-close,salami-voice-spf-ready}.patch \
    > "$out/inputs.sha256"

camera_patches=(
    phb110-camera-perf salami-imx890-power-up phb110-imx890-cphy
    phb110-imx890-salami-tables phb110-imx890-salami-mode phb110-imx890-rx
    phb110-imx890-rdi phb110-imx890-rup phb110-imx890-stream phb110-imx890-stop
    phb110-camera-aux phb110-camera-latency phb110-camss-unwind phb110-cci-fix
)

# 1. Build unified full kernel + in-tree modules + camera out-of-tree modules (m1).
echo "=== [1/5] Building unified kernel & modules (m1) ==="
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$odm" "$out/m1" "$release" "${camera_patches[@]}" <<'M1BUILD'
repo=$1 work=$2 base=$3 guard=$4 odm=$5 m1=$6 release=$7
shift 7
camera_patches=("$@")
mount --bind "$m1/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$m1/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$m1/$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$guard/modules-$name-upper:$base/work/$name,upperdir=$m1/$name-upper,workdir=$m1/$name-work" \
        "$work/$name"
done
src=$work/kernel obj=$work/kernel-build
export KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
unset KBUILD_BUILD_TIMESTAMP KBUILD_BUILD_VERSION
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$obj/.config"
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
git -C "$src" diff --binary --abbrev=9 HEAD | cmp - "$guard/modules.patch"

for patch in salami-mm-history salami-mdss-checked-resume salami-msm-checked-commit; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done
git -C "$src" add -N -- include/soc/qcom/salami-mm.h
git -C "$src" diff --binary --abbrev=9 HEAD > "$m1/lab-modules.patch"
(cd "$m1"; echo '7b7b8917c5aee577e3f2d86673355e65c52f4c81cd72fc10323f5d56fb7597e5  lab-modules.patch' | sha256sum -c -)

for patch in "${camera_patches[@]}"; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done

fragments=(
    "$repo/config/docker-netfilter.config"
    "$repo/config/phosh-server.config"
    "$repo/config/phosh-nfs.config"
    "$repo/config/phosh-apparmor.config"
    "$repo/config/phosh-unified-extras.config"
    "$repo/config/phosh-watchdog.config"
)
(cd "$obj"; "$src/scripts/kconfig/merge_config.sh" -m .config "${fragments[@]}")
"$src/scripts/config" --file "$obj/.config" -m VIDEO_IMX890
kmake() { make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" "$@"; }
kmake olddefconfig

grep -hE '^(CONFIG_|# CONFIG_.* is not set$)' "${fragments[@]}" | sort -u > "$m1/wanted"
echo 'CONFIG_VIDEO_IMX890=m' >> "$m1/wanted"
sort -u -o "$m1/wanted" "$m1/wanted"
grep -Fxf "$m1/wanted" "$obj/.config" | sort | cmp - "$m1/wanted"
grep -Fxq 'CONFIG_EXFAT_FS=m' "$obj/.config" || grep -Fxq 'CONFIG_EXFAT_FS=y' "$obj/.config"
cp "$obj/.config" "$m1/kernel.config"

kmake vmlinux
kmake modules
cmp "$m1/kernel.config" "$obj/.config"
kmake INSTALL_MOD_PATH="$m1/root" INSTALL_MOD_STRIP=1 DEPMOD=true modules_install

cp "$obj/Module.symvers" "$m1/Module.symvers"
cp "$repo/drivers/camera/phb110-aux/"{Kbuild,phb110-aux.c} "$m1/aux-build/"
python3 "$repo/drivers/camera/phb110-aux/modes.py" "$odm" "$src" "$m1/aux-build/phb110-modes.h"
kmake M="$m1/aux-build" modules
cp "$repo/drivers/camera/phb110-vcm/"{Kbuild,phb110-vcm.c} "$m1/vcm-build/"
kmake M="$m1/vcm-build" modules

mroot=$m1/root/lib/modules/$release
unlink "$mroot/build"
install -d "$mroot/extra"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/extra/phb110-aux.ko" "$m1/aux-build/phb110-aux.ko"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/extra/phb110-vcm.ko" "$m1/vcm-build/phb110-vcm.ko"
depmod -b "$m1/root" -e -F "$obj/System.map" "$release" 2> "$m1/depmod.log"
test ! -s "$m1/depmod.log"

# Verify every required module exists in the unified tree
for mod in \
    msm qcom-iris system_heap cma_heap i2c-qcom-cci imx890 qcom-camss \
    phb110-aux phb110-vcm cifs nls_utf8 nfsd wireguard zram overlay \
    br_netfilter nf_nat nf_tables rfcomm uhid dm-crypt xfs exfat \
    softdog gunyah_wdt kheaders \
    snd-q6apm q6apm-dai q6apm-lpass-dais q6prm; do
    if ! grep -Eq "/${mod}\.ko([.:]|$)" "$mroot/modules.dep" "$mroot/modules.builtin"; then
        echo "MISSING required module: $mod" >&2
        exit 1
    fi
done

cp "$mroot"/kernel/{drivers/gpu/drm/msm/msm.ko,drivers/media/platform/qcom/iris/qcom-iris.ko} "$m1/modules/"
cp "$obj/System.map" "$m1/System.map"
(cd "$m1"; find root -type f -print0 | sort -z | xargs -0 sha256sum > tree.sha256)

# Export arm64 external-module build tree (headers + arm64 fixdep/modpost) for on-device DKMS/module builds
hdr_stage="$obj/.extmod-headers"
rm -rf "$hdr_stage"
(
    cd "$obj"
    srctree="$src" SRCARCH=arm64 CC="aarch64-linux-gnu-gcc" HOSTCC="gcc" MAKE="make" \
        sh "$src/scripts/package/install-extmod-build" "$hdr_stage"
)
cp "$obj/.config" "$hdr_stage/.config"
aarch64-linux-gnu-readelf -h "$hdr_stage/scripts/basic/fixdep" | grep -Fq 'Machine:                           AArch64'
aarch64-linux-gnu-readelf -h "$hdr_stage/scripts/mod/modpost" | grep -Fq 'Machine:                           AArch64'
install -d "$m1/headers-root/usr/src"
mv "$hdr_stage" "$m1/headers-root/usr/src/linux-headers-$release"
M1BUILD

# 2. Build Dec-24 audio-fixed voice modules + salami-voice-format.ko against unified m1 ABI (e1).
echo "=== [2/5] Building Dec-24 audio-fixed voice modules (e1) ==="
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$out/m1" "$out/e1" "$release" <<'E1BUILD'
repo=$1 work=$2 base=$3 guard=$4 m1=$5 e1=$6 release=$7
mount --bind "$e1/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$e1/tmp" /tmp
for tree in kernel kernel-build; do
    mkdir "$e1/$tree-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$m1/$tree-upper:$guard/modules-$tree-upper:$base/work/$tree,upperdir=$e1/$tree-upper,workdir=$e1/$tree-work" \
        "$work/$tree"
done
src=$work/kernel obj=$work/kernel-build
export KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
cmp "$m1/kernel.config" "$obj/.config"
cmp "$m1/Module.symvers" "$obj/Module.symvers"
kmake() { make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" "$@" modules; }

cp "$repo/scripts/probes/salami-voice-format.c" "$e1/src/"
printf '%s\n' 'obj-m += salami-voice-format.o' > "$e1/src/Kbuild"
KCFLAGS="-fdebug-prefix-map=$e1/src=/salami/voice-format" kmake M="$e1/src"
aarch64-linux-gnu-strip --strip-debug -o "$e1/salami-voice-format.ko" "$e1/src/salami-voice-format.ko"

git -C "$src" apply -R "$repo/patches/salami-q6apm-spf-ready.patch"
git -C "$src" diff --exit-code HEAD -- sound/soc/qcom/qdsp6
for patch in audioreach tx-logging graph-guard cal-guard graph-close spf-ready; do
    git -C "$src" apply "$repo/patches/salami-voice-$patch.patch"
done
kmake
cmp "$m1/kernel.config" "$obj/.config"
abi() { awk -F '\t' '$3 !~ /^sound\/soc\/qcom\/qdsp6\/(snd-q6apm|q6apm-dai|q6apm-lpass-dais)$/' "$1" | sort; }
diff -u <(abi "$m1/Module.symvers") <(abi "$obj/Module.symvers")
for name in snd-q6apm q6apm-dai q6apm-lpass-dais q6prm; do
    aarch64-linux-gnu-strip --strip-debug -o "$e1/voice/$name.ko" "$obj/sound/soc/qcom/qdsp6/$name.ko"
    vermagic=$(modinfo -F vermagic "$e1/voice/$name.ko")
    [[ ${vermagic%% *} == "$release" ]]
done
cp "$obj/Module.symvers" "$e1/Module.symvers"
(cd "$e1"; sha256sum salami-voice-format.ko voice/*.ko Module.symvers > SHA256SUMS)
E1BUILD

# Save audio-fix-unified copy (same exact fixed modules, for inspection/archival)
cp "$out/e1/voice/"*.ko "$out/audio-fix-unified/"
(cd "$out/audio-fix-unified"; sha256sum *.ko > SHA256SUMS)

# Package arm64 kernel headers .deb using e1's final Module.symvers (matches running audio-fixed modules)
echo "=== [2.5/5] Packaging arm64 kernel headers .deb ==="
hdr_pkg="$out/m1/headers-root"
hdr_ver="1+salami$(date +%Y%m%dT%H%M%SZ)"
cp "$out/e1/Module.symvers" "$hdr_pkg/usr/src/linux-headers-$release/Module.symvers"
install -d -m 0755 "$hdr_pkg/DEBIAN"
hdr_kb=$(du -sk "$hdr_pkg/usr" | awk '{print $1}')
cat > "$hdr_pkg/DEBIAN/control" <<EOF
Package: linux-headers-${release}
Version: ${hdr_ver}
Architecture: arm64
Maintainer: OnePlus 11 Ubuntu Project <salami@localhost>
Installed-Size: ${hdr_kb}
Depends: gcc, make
Section: kernel
Priority: optional
Description: Linux kernel headers and arm64 Kbuild scripts for ${release}
 Out-of-tree and DKMS module build tree for OnePlus 11 (PHB110) unified kernel.
 /lib/modules/${release}/build is provided as a symlink by the paired initramfs.
EOF
(cd "$hdr_pkg" && find usr -type f | LC_ALL=C sort | xargs md5sum > DEBIAN/md5sums)
chmod -R a+rX "$hdr_pkg/usr"
dpkg-deb --root-owner-group --build "$hdr_pkg" "$out/linux-headers-${release}_${hdr_ver}_arm64.deb"
(cd "$out" && sha256sum "linux-headers-${release}_${hdr_ver}_arm64.deb" > linux-headers.sha256)

# 3. Assemble persistent writable-userdata initramfs with embedded Dec-24 fixed voice modules (k1).
echo "=== [3/5] Assembling persistent unified initramfs (k1) ==="
cp "$out/m1/modules/"*.ko "$out/k1/modules/"
cp "$usb/usb-gadget" "$out/k1/"
python3 - "$repo" "$base" "$usb" "$voice" "$archive" "$out/m1" "$out/e1" "$out/k1" "$release" <<'PY'
import io, runpy, subprocess, sys, tarfile
from pathlib import Path

repo, base, usb, voice_dir, archive, m1, e1, k1 = map(Path, sys.argv[1:9])
release = sys.argv[9]
scripts = repo / "scripts"
voice = runpy.run_path(str(scripts / "peripherals/phb110-voice-pair.py"))
mm = runpy.run_path(str(scripts / "prepare-salami-mm-boot.py"))
cpio = runpy.run_path(str(scripts / "phb110-initramfs.py"))
once, sha, check = mm["once"], mm["sha"], voice["check"]

root = m1 / "root/lib/modules" / release
msm_sha = sha((m1 / "modules/msm.ko").read_bytes())
iris_sha = sha((m1 / "modules/qcom-iris.ko").read_bytes())

# Build full-modules.tar (contains unified in-tree + camera + VCM + server/NFS/BT/dm-crypt/XFS modules)
data = {"modules/" + name: body for name, body in voice["files"](root).items()}
data["module.sha256"] = voice["manifest"](data)
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as tar:
    for name, body in sorted(data.items()):
        m = tarfile.TarInfo(name)
        m.mode = 0o644
        m.size = len(body)
        tar.addfile(m, io.BytesIO(body))
payload = buf.getvalue()
(k1 / "full-modules.tar").write_bytes(payload)

# Prepare guard handoff script with full-modules + IRQ split + writable userdata
config = usb / "guard-trial/kernel.config"
v3 = repo / "config/phb110-iris-v3"
stock_iris = mm["IRIS"]
if iris_sha != stock_iris:
    mm["IRIS"] = iris_sha
    mm["render_pair"].__globals__["IRIS"] = iris_sha
script = mm["render_pair"](v3, k1 / "modules", config, msm_sha).decode()
if iris_sha != stock_iris:
    iris_bid = subprocess.check_output(
        ["readelf", "-n", str(k1 / "modules/qcom-iris.ko")], text=True
    )
    import re
    m = re.search(r"Build ID:\s*([0-9a-f]{40})", iris_bid)
    voice["need"](m is not None, "missing GNU build-id in qcom-iris.ko")
    script = script.replace("f0c1abadf105880c86b6f8813c4bc38fd5aefa31", m.group(1))
    stage_m = re.search(
        r"cat > \"\$mm_run/iris-stage\" <<'SALAMI_MM_STAGE' \|\| return 1\n(.*?\n)SALAMI_MM_STAGE\n    mm_check \"\$mm_run/iris-stage\" ([0-9a-f]{64})",
        script,
        re.S,
    )
    voice["need"](stage_m is not None, "missing iris-stage heredoc/check")
    new_stage_sha = sha(stage_m.group(1).encode())
    script = once(
        script,
        f'mm_check "$mm_run/iris-stage" {stage_m.group(2)}',
        f'mm_check "$mm_run/iris-stage" {new_stage_sha}',
    )
hook = (scripts / "initramfs/full-modules.sh.in").read_text()
hook = once(hook, "__ARCHIVE__", sha(payload))
hook = once(hook, "__INDEX__", sha((root / "modules.dep.bin").read_bytes()))
script = once(script, "mm_originals && mm_prepare ||", hook + "mm_originals && mm_prepare && full_prepare ||")
script = once(script, "if mm_originals &&", "if mm_originals && full_bind &&")

anchor = "umount /newroot\nenable_userdata\n"
script = once(script, anchor, '''if [ "$board" = salami ]; then
    if /bin/sh /bin/phb110-irq split >> /run/evidence/report.txt 2>&1; then
        report "IRQ trial split verified"
    else
        report "IRQ trial split skipped or failed, check report"
    fi
fi
''' + anchor)

voice["need"](
    "enable_userdata" in script and "salami-trial-reset" not in script and "server.tar" not in script,
    "persistent unified handoff check failed",
)

staging = k1 / "full-guard"
(staging / "guard-handoff").write_bytes(script.encode())
base_cpio = cpio["compose"](
    (base / "stock.cpio").read_bytes(),
    k1 / "modules",
    script.encode(),
    gadget=(usb / "usb-gadget").read_bytes(),
)
(staging / "guard.cpio").write_bytes(base_cpio)

# Stage voice templates using bd80720 source files for exact input manifest match,
# then substitute the unified Dec-24 audio-fixed voice .ko + format .ko into the staged templates.
vroot = k1 / "voice-root"
for part in ("modules", "format", *voice["PACKAGES"]):
    manifest = voice_dir / part / "inputs.sha256"
    if not manifest.is_file():
        continue
    for line in manifest.read_text().splitlines():
        want, rel = line.split()
        dst = vroot / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        src_path = repo / rel
        if sha(src_path.read_bytes()) == want:
            if not dst.exists():
                dst.symlink_to(src_path)
        else:
            body = subprocess.check_output(["git", "-C", str(repo), "show", f"bd80720:{rel}"])
            voice["need"](sha(body) == want, f"voice input mismatch at bd80720: {rel}")
            dst.write_bytes(body)
for extra_rel in ("scripts/phb110-initramfs.py", "scripts/initramfs/usb-voice-stage.sh"):
    dst = vroot / extra_rel
    dst.parent.mkdir(parents=True, exist_ok=True)
    if not dst.exists():
        dst.symlink_to(repo / extra_rel)

# First run install_inputs using original voice_dir so original manifests verify cleanly
voice["install_inputs"].__globals__["ROOT"] = vroot
voice["install_inputs"](voice_dir, archive, k1)

# Substitute the unified Dec-24 fixed audio modules into templates/base and update files.sha256
# AND update templates/base stock.sha256 for the unified kernel's unpatched qdsp6 modules!
tpl_base = k1 / "templates/base"
tpl_voice = tpl_base / "usr/lib/salami/voice"
stock_lines = []
for line in (tpl_voice / "stock.sha256").read_text().splitlines():
    digest, rel = line.split()
    prefix = f"usr/lib/modules/{release}/"
    if rel.startswith(prefix):
        mod_path = root / rel.removeprefix(prefix)
        stock_lines.append(f"{sha(mod_path.read_bytes())}  {rel}")
    else:
        stock_lines.append(line)
(tpl_voice / "stock.sha256").write_text("\n".join(stock_lines) + "\n")

fsums_path = tpl_voice / "files.sha256"
fsums = dict(reversed(line.split()) for line in fsums_path.read_text().splitlines())
mounted_path = tpl_voice / "mounted.sha256"
mounted_lines = []
new_mod_shas = {}
for mod in ("snd-q6apm", "q6apm-dai", "q6apm-lpass-dais", "q6prm"):
    new_bytes = (e1 / "voice" / f"{mod}.ko").read_bytes()
    (tpl_voice / f"{mod}.ko").write_bytes(new_bytes)
    h = sha(new_bytes)
    fsums[f"usr/lib/salami/voice/{mod}.ko"] = h
    new_mod_shas[f"usr/lib/modules/{release}/kernel/sound/soc/qcom/qdsp6/{mod}.ko"] = h
for line in mounted_path.read_text().splitlines():
    digest, rel = line.split()
    mounted_lines.append(f"{new_mod_shas.get(rel, digest)}  {rel}")
mounted_bytes = ("\n".join(mounted_lines) + "\n").encode()
mounted_path.write_bytes(mounted_bytes)
fsums["usr/lib/salami/voice/mounted.sha256"] = sha(mounted_bytes)
fsums_path.write_text("".join(f"{h}  {p}\n" for p, h in sorted(fsums.items())))

# Substitute unified salami-voice-format.ko into templates/uplink
tpl_uplink = k1 / "templates/uplink/usr/lib/salami/voice-uplink"
(tpl_uplink / "format.ko").write_bytes((e1 / "salami-voice-format.ko").read_bytes())

# Inject voice hook + extra cpio entries using the exact phb110-voice-pair.py stage() algorithm
# (cpio["compose"] does not accept extra= directly).
pad = cpio["pad"]
handoff = (staging / "guard-handoff").read_bytes()
tail = b"for m in dev proc sys run; do"
voice["need"](handoff.count(tail) == 1, "unexpected guard handoff tail anchor")
hook_bytes = voice["HOOK"] + b'[ -s /run/salami-usb-voice/active ] || diagnostics "REJECT server voice pair"\n'
updated = handoff.replace(tail, hook_bytes + tail)
(k1 / "guard-handoff").write_bytes(updated)
subprocess.run(["sh", "-n", str(k1 / "guard-handoff")], check=True)
helper = (scripts / "initramfs/usb-voice-stage.sh").read_bytes()
subprocess.run(["sh", "-n", str(scripts / "initramfs/usb-voice-stage.sh")], check=True)

extra_all = [
    (b"etc/usb-voice.tar", voice["archive"](k1)),
    (b"bin/usb-voice-stage", helper),
    (b"etc/full-modules.tar", payload),
    (b"bin/phb110-irq", (scripts / "initramfs/phb110-irq.sh").read_bytes()),
]

off = 0
found = False
while off < len(base_cpio):
    hdr = base_cpio[off:off+110]
    voice["need"](hdr.startswith(b"070701"), "invalid cpio header")
    count, size = int(hdr[94:102], 16), int(hdr[54:62], 16)
    start = (off + 110 + count + 3) & ~3
    end = (start + size + 3) & ~3
    name = base_cpio[off+110:off+109+count]
    if name == b"bin/userdata-root":
        voice["need"](base_cpio[start:start+size] == handoff, "wrong embedded guard script")
        result = bytearray(base_cpio[:off])
        for index, (path, body) in enumerate(extra_all):
            fields = (0x77000 + index, 0o100400, 0, 0, 1, 0, len(body), 0, 0, 0, 0, len(path)+1, 0)
            result += pad(b"070701" + b"".join(b"%08x" % i for i in fields) + path + b"\0") + pad(body)
        result += hdr[:54] + b"%08x" % len(updated) + base_cpio[off+62:start] + pad(updated) + base_cpio[end:]
        (k1 / "guard.cpio").write_bytes(pad(bytes(result), 512))
        found = True
        break
    off = end
voice["need"](found, "missing bin/userdata-root in guard.cpio")
voice["pair"](k1, "usb", usb / "kernel.notes")
print(f"STAGED_UNIFIED_VOICE_OK msm={msm_sha[:12]} iris={iris_sha[:12]} cpio={len((k1 / 'guard.cpio').read_bytes())}")
PY

# 4. Build matching unified Image + embedded/appended DTB (IRQ split + all 4 cameras + 3 VCMs + server/NFS/AA/extras).
echo "=== [4/5] Building unified Image, DTB & AVB boot.img (k1) ==="
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$usb" "$split1" "$out/m1" "$out/k1" <<'IMG'
repo=$1 work=$2 base=$3 guard=$4 usb=$5 split1=$6 m1=$7 k1=$8
py=$repo/scripts/peripherals/phb110-voice-pair.py
mount --bind "$k1/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$k1/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$k1/$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$split1/$name-upper:$usb/$name-upper:$guard/image-$name-upper:$base/work/$name,upperdir=$k1/$name-upper,workdir=$k1/$name-work" \
        "$work/$name"
done
src=$work/kernel
obj=/tmp/salami-userdata-boot.CFPRLg/obj
mkdir -p "$obj"
mount --move "$work/kernel-build" "$obj"
install -m 0400 "$k1/guard.cpio" "${obj%/*}/userdata.cpio"
grep -Fq 'oneplus,salami-voice-pair' "$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts"

# Apply camera patches that touch DTS/headers if not already applied via split1 (split1 has none of camera_patches)
for patch in phb110-camera-perf salami-imx890-power-up phb110-imx890-cphy \
    phb110-imx890-salami-tables phb110-imx890-salami-mode phb110-imx890-rx \
    phb110-imx890-rdi phb110-imx890-rup phb110-imx890-stream phb110-imx890-stop \
    phb110-camera-aux phb110-camera-latency phb110-camss-unwind phb110-cci-fix; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done

{
    printf '\n#define PHB110_IMX890_CPHY\n#define PHB110_SALAMI_MODE\n#define PHB110_VCM\n'
    cat "$repo/config/salami-camera-trial.dtsi"
    printf '\n#define PHB110_S5K3P9\n#define PHB110_IMX581\n#define PHB110_IMX709\n'
    cat "$repo/config/salami-camera-aux.dtsi"
} >> "$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts"

# Merge all unified config fragments into k1 Image config
fragments=(
    "$repo/config/docker-netfilter.config"
    "$repo/config/phosh-server.config"
    "$repo/config/phosh-nfs.config"
    "$repo/config/phosh-apparmor.config"
    "$repo/config/phosh-unified-extras.config"
    "$repo/config/phosh-watchdog.config"
)
(cd "$obj"; "$src/scripts/kconfig/merge_config.sh" -m .config "${fragments[@]}")
"$src/scripts/config" --file "$obj/.config" -m VIDEO_IMX890
make -s -C "$src" O="$obj" LOCALVERSION= olddefconfig
config() { sed -E '/^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=/d' "$1"; }
diff -u <(config "$m1/kernel.config") <(config "$obj/.config")

export KBUILD_BUILD_USER=root KBUILD_BUILD_VERSION=4 KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$k1/weak.mk"
MAKEFILES="$k1/weak.mk" make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$k1/guard.cpio"
awk '$3=="vmlinux"' "$m1/Module.symvers" | cmp - "$obj/vmlinux.symvers"

cp "$obj/arch/arm64/boot/Image" "$k1/cam-check/Image"
cp "$obj/System.map" "$k1/cam-check/System.map"
cp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" "$k1/cam-check/salami.dtb"
cp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" "$k1/salami.dtb"
cat > "$k1/cam-check/SOURCES.txt" <<'SRC'
mode=salami
aux=s5k3p9 imx581 imx709
vcm=ak7377+dw9800s
SRC
python3 "$repo/scripts/probes/imx890/verify.py" "$k1/cam-check"
cp "$obj/vmlinux.symvers" "$k1/"
cp "$obj/.config" "$k1/guard-trial-kernel.config"
aarch64-linux-gnu-objcopy --dump-section .notes="$k1/kernel.notes" "$obj/vmlinux" "$k1/tmp/vmlinux-copy"
python3 "$py" pair "$k1" combined "$k1/kernel.notes"
python3 - "$obj" "$k1" <<'FINISH'
import runpy, sys
from pathlib import Path
obj, k1 = map(Path, sys.argv[1:3])
py = runpy.run_path("scripts/peripherals/phb110-voice-pair.py")
pair = (k1 / "combined/pair").read_text().strip()
assert pair == py["sha"]((k1 / "kernel.notes").read_bytes()) + " " + py["sha"]((k1 / "combined/runtime.sha256").read_bytes())
arm = obj / "arch/arm64/boot"
template = arm / "dts/qcom/sm8550-oneplus-salami.dtb"
tree = template.read_bytes()
marker = py["RESERVED"].encode() + b"\0"
assert tree.count(marker) == 1
image = (arm / "Image").read_bytes()
symbols = obj / "System.map"
start, end = py["builtin"](image, symbols, tree)
filled = tree.replace(marker, pair.encode() + b"\0")
assert len(tree) == len(filled)
(k1 / "salami.dtb").write_bytes(filled)
packed = image[:start] + filled + image[end:]
py["builtin"](packed, symbols, filled)
(obj / "Image-dtb").write_bytes(packed + filled)
print("Verified linked built-in and appended unified Salami DTBs", start, end)
FINISH
export MKBOOTIMG=$guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$guard/tools/avb/avbtool.py
SALAMI_BOOT_ONLY=1 sh "$guard/tools/package-kernel.sh" "$src" "$obj" "$k1/guard-trial" unified
grep -Fq 'boot: Successfully verified' "$k1/guard-trial/evidence/avb.txt"
[[ $(stat -c %s "$k1/guard-trial/boot.img") == 201326592 ]]
IMG

# 5. Rebuild Hall-slider out-of-tree modules against unified m1 ABI & verify fdtoverlay + generate 4-row boards.all.
echo "=== [5/5] Rebuilding Hall-slider modules & generating 4-row boards table ==="
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$out/m1" "$out/k1" "$out" <<'HALL'
repo=$1 work=$2 base=$3 guard=$4 m1=$5 k1=$6 out=$7
mount --bind "$out/hall-view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
for tree in kernel kernel-build; do
    mkdir "$out/hall-$tree-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$m1/$tree-upper:$guard/modules-$tree-upper:$base/work/$tree,upperdir=$out/hall-$tree-upper,workdir=$out/hall-$tree-work" \
        "$work/$tree"
done
obj=$work/kernel-build
bash "$repo/scripts/peripherals/build-peripheral-modules.sh" "${work%/*}" "$out/hall-mods" --hall-runtime
"$obj/scripts/dtc/fdtoverlay" -i "$k1/salami.dtb" -o "$out/hall-dt-check/merged.dtb" "$out/hall-mods/salami-hall-live.dtbo"
"$obj/scripts/dtc/dtc" -q -I dtb -O dts "$k1/salami.dtb" -o "$out/hall-dt-check/base.dts"
"$obj/scripts/dtc/dtc" -q -I dtb -O dts "$out/hall-dt-check/merged.dtb" -o "$out/hall-dt-check/merged.dts"
node() { sed -n "/^[[:space:]]*$2 {$/,/^[[:space:]]*};$/p" "$out/hall-dt-check/$1.dts"; }
node base pinctrl@f100000 | grep -F 'phandle = <0x7b>;'
node base i2c@884000 | grep -F 'status = "disabled";'
node merged i2c@884000 | grep -F 'status = "okay";'
node merged hall-sensor@c | grep -F 'interrupts = <0x11 0x02>;'
node merged hall-sensor@d | grep -F 'interrupts = <0x0e 0x02>;'
echo HALL_FDTOVERLAY_PASS
HALL

python3 -IB - "$repo" "$out/k1" "$split_cam1" "$split1" "$k2" "$out" <<'BOARDS'
import runpy, sys
from pathlib import Path
repo, u, sc, s1, k2, out = map(Path, sys.argv[1:7])
mod = runpy.run_path(str(repo / "scripts/peripherals/phb110-mobile-boards.py"))
rows = [
    mod["board"]("unified", u),
    mod["board"]("split-cam1", sc),
    mod["board"]("split1", s1),
    mod["board"]("k2", k2),
]
for i in (1, 3, 7):
    assert len({r.split()[i] for r in rows}) == len(rows), f"duplicate field {i} in boards"
(out / "boards.row").write_text(rows[0] + "\n")
(out / "boards.all").write_text("\n".join(rows) + "\n")
print("BOARDS_4_OK")
for r in rows:
    print(" ", r.split()[0], r.split()[1][:12], r.split()[3][:12], r.split()[6])
BOARDS

# Write manifests
cp "$out/inputs.sha256" "$out/k1/inputs.sha256"
printf '%s\n' "--irq-split" > "$out/k1/irq-trial"
notes=$(sha256sum "$out/k1/kernel.notes" | cut -d' ' -f1)
sed "s/^NOTES = \"40bb91da39d468706168dfb2e33a7eae4eedec4d47abec746e3756ee6dacff29\"$/NOTES = \"$notes\"/" \
    "$repo/scripts/phb110-mdss-idle.py" > "$out/k1/phb110-mdss-idle.py"
grep -Fxq "NOTES = \"$notes\"" "$out/k1/phb110-mdss-idle.py"
(cd "$out/k1"
 cp "$out/m1/tree.sha256" full-modules.sha256
 sha256sum inputs.sha256 installed.sha256 full-modules.tar full-modules.sha256 guard.cpio guard-handoff usb-gadget salami.dtb kernel.notes \
    vmlinux.symvers irq-trial phb110-mdss-idle.py modules/*.ko {usb,combined}/{SHA256SUMS,pair,runtime.sha256,*.deb} \
    guard-trial/{boot.img,kernel.config,Image,evidence/avb.txt} > SHA256SUMS
 sha256sum --strict --quiet -c SHA256SUMS
 grep -E '(boot\.img|kernel\.notes)$' SHA256SUMS)

echo "PHB110 unified image built cleanly (writable userdata, NO trial timer)."
