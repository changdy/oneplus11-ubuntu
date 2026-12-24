#!/usr/bin/env bash
# Build a matched internal upgrade from the two approved kernel releases.
set -euo pipefail
umask 077
if [[ $EUID != 0 || ( $# != 10 && ! ( $# == 12 && $1 == --rebuild ) ) ]]; then
    echo "Usage as Linux root: $0 BASE GUARD MODULES SPLIT1 K2 PHOSH_WORK HEXAGONRPC DEPS GLIB NEW_OUTPUT" >&2
    echo "  or: $0 --rebuild BASE GUARD USB VOICE INSTALLED K2 PHOSH_WORK HEXAGONRPC DEPS GLIB NEW_OUTPUT" >&2
    exit 2
fi
cd "$(dirname "$0")/../.."
repo=$PWD
if [[ $1 == --rebuild ]]; then
    [[ $# == 12 ]]
    shift
    dest=$(realpath -m "${11}")
    mkdir "$dest"
    bash scripts/peripherals/build-phb110-full-modules.sh "$1" "$2" "$dest/modules"
    bash scripts/peripherals/build-phb110-usb-voice.sh "$1" "$2" "$3" "$4" "$5" \
        "$dest/kernel" --full "$dest/modules" --irq-split
    bash scripts/peripherals/build-phb110-mobile.sh "$1" "$2" "$dest/modules" "$dest/kernel" \
        "$6" "$7" "$8" "$9" "${10}" "$dest/paired"
    ln -s paired/artifacts "$dest/artifacts"
    exit 0
fi
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
mods=$(realpath -e "$3")
split=$(realpath -e "$4")
fallback=$(realpath -e "$5")
phosh=$(realpath -e "$6")
out=$(realpath -m "${10}")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for p in "$base" "$guard" "$mods" "$out" "$repo" "$split" "$fallback"; do
    [[ $p != "$work"* && $p != *[,:]* ]]
done
mkdir "$out"
export LC_ALL=C
command -v glib-compile-resources >/dev/null || { echo 'Install libglib2.0-dev-bin' >&2; exit 1; }
git rev-parse HEAD > "$out/source.commit"
sha256sum scripts/build.sh scripts/peripherals/{build-phb110-mobile,build-peripheral-modules,package-hall-installed,build-salami-ssc,build-salami-ssc-proxy,match-phb110-board,run-salami-ssc-once,run-salami-light}.sh \
    scripts/peripherals/{phb110-mobile-boards,upgrade-phb110-mobile,run-salami-ssc-once,stage-salami-ssc-live,extract-stock-table}.py \
    drivers/hall/salami-hall-blob.S \
    scripts/peripherals/salami-ssc-{direct.c,reads.h} scripts/{stage-salami-hall-slider,probe-salami-hall-runtime,salami-hall-slider-service,package-salami-ssc-proxy}.sh \
    scripts/{salami-slider-osd,stage-salami-ssc-config}.py scripts/initramfs/hall-slider-probe.sh \
    scripts/probes/{read-hall-slider,mxm1120-slider,salami-hall-identify,salami-hall-runtime-overlay}.c \
    scripts/probes/{salami-runtime-overlay.h,check-salami-light.py,with-phb110-gcc.sh} \
    config/{salami-hall-live-overlay.dts,salami-hall-runtime.conf,salami-hall-slider.service,salami-slider-osd.service,70-salami-feedbackd.rules} \
    config/{salami-ssc-display.service,90-salami-ssc-display.conf,81-salami-ssc-accelerometer.rules,91-salami-display.gschema.override} \
    config/{phb110-split1-20261216,phb110-full-20261215}.sha256 \
    patches/{hexagonrpc-salami-*,salami-ssc-proxy-startup,salami-ist8801-*}.patch \
    references/salami-mainline/patches/0005-input-drivers.patch > "$out/inputs.sha256"
(cd "$guard"
 echo '150bb71216ae0cf533a55db1f98c6703f35b08fb3425773e3fbca38ea89d844c  SHA256SUMS' | sha256sum -c -
 sha256sum --strict --quiet -c SHA256SUMS)
(cd "$mods"
 sha256sum --strict -c - <<'SUMS'
099559e4faa2be0fe55f9bf72daffba841569be6ddad7b172922813406c30577  kernel.config
6058af14098827d08fb8214f33fc0621aefe3b3811b7e1d8ad5638e4edb8e55b  Module.symvers
7b7b8917c5aee577e3f2d86673355e65c52f4c81cd72fc10323f5d56fb7597e5  lab-modules.patch
93bbbf030b37396c6875713a4572cfee90eddb6cc296d0fa32898308c4948b22  tree.sha256
SUMS
 sha256sum --strict --quiet -c SHA256SUMS tree.sha256)
for build in "$split" "$fallback"; do
    cmp "$mods/tree.sha256" "$build/full-modules.sha256"
done
# m1 predates the --server option. Verify its actual recipe from Git.
recipe=scripts/peripherals/build-phb110-full-modules.sh
if grep -Fqx "e383f4150632600c04b37ca34e481b6ed618ef3e65d5a2dd4b2503c81221b02d  $recipe" "$mods/inputs.sha256"; then
    git show fac26ec4d2c767dfaee89b5b0dc68054f3d60a7f:"$recipe" | sha256sum | cut -d' ' -f1 |
        cmp - <(awk -v f="$recipe" '$2==f {print $1}' "$mods/inputs.sha256")
    awk -v f="$recipe" '$2!=f' "$mods/inputs.sha256" | sha256sum --strict --quiet -c -
else
    sha256sum --strict --quiet -c "$mods/inputs.sha256"
fi
# Recreate the original module build view without modifying any input.
mkdir -p "$out"/view/{kernel,kernel-build,initramfs}
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$work" "$base" "$guard" "$mods" "$out" "$split" "$fallback" <<'BUILD'
work=$1 base=$2 guard=$3 mods=$4 out=$5
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
for tree in kernel kernel-build; do
    mkdir "$out/$tree-"{upper,work}
    mount -t overlay overlay -o "lowerdir=$mods/$tree-upper:$guard/modules-$tree-upper:$base/work/$tree,upperdir=$out/$tree-upper,workdir=$out/$tree-work" "$work/$tree"
done
obj=$work/kernel-build
cmp "$mods/kernel.config" "$obj/.config"
cmp "$mods/Module.symvers" "$obj/Module.symvers"
git -C "$work/kernel" diff --binary --abbrev=9 HEAD | cmp - "$mods/lab-modules.patch"
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$obj/.config"
bash scripts/peripherals/build-peripheral-modules.sh "${work%/*}" "$out/modules" --hall-runtime
bash scripts/peripherals/package-hall-installed.sh "${work%/*}" "$6" "$out/modules" "$out/hall" --mobile "$7"
BUILD
bash scripts/peripherals/build-salami-ssc.sh "$7" "$8" "$phosh/rootfs" "$out/ssc"
bash scripts/peripherals/build-salami-ssc-proxy.sh "$8" "$9" "$phosh/rootfs" "$out/proxy"
sha256sum --strict --quiet -c "$out/inputs.sha256"
for dir in hall ssc proxy/packages; do
    (cd "$out/$dir"; sha256sum --strict --quiet -c SHA256SUMS)
done
release=$out/artifacts
mobile=$release/mobile
mkdir -p "$mobile/packages"
cp -a "$out/ssc/bin" "$mobile/"
cp "$out/hall/package/usr/lib/salami/hall-slider/"{boards,match-phb110-board.sh} "$mobile/bin/"
install -m 755 scripts/peripherals/upgrade-phb110-mobile.py "$mobile/upgrade.py"
cp "$out/hall/salami-hall-slider_arm64.deb" "$mobile/packages/salami-hall-slider.deb"
cp "$out/proxy/packages/iio-sensor-proxy_3.9-1+salami2_arm64.deb" "$mobile/packages/iio-sensor-proxy.deb"
cp "$out/proxy/packages/libssc2_0.4.4-2.1_arm64.deb" "$mobile/packages/libssc2.deb"
(
    cd "$mobile"
    for deb in packages/*.deb; do
        dpkg-deb --show --showformat='${Package}\t${Version}\t${Architecture}\n' "$deb"
    done > packages.tsv
    sha256sum bin/* > SHA256SUMS
    sha256sum SHA256SUMS bin/* packages/*.deb upgrade.py packages.tsv > RELEASE.sha256
    python3 -IB upgrade.py verify
)
cp "$out/"{source.commit,inputs.sha256} "$release/"
cp "$mods/SHA256SUMS" "$release/modules.sha256"
cp "$out/proxy/packages/SOURCES.txt" "$release/proxy-sources.txt"
printf 'phb110-mobile-%s-%s\n' "$(date -u +%Y%m%dT%H%M%SZ)" "$(cut -c1-12 "$out/source.commit")" > "$release/build-id.txt"
cp "$split/guard-trial/boot.img" "$release/split1.img"
cp "$fallback/guard-trial/boot.img" "$release/k2.img"
(
    cd "$release"
    awk '{print $4 "  " $1 ".img"}' mobile/bin/boards | sha256sum --strict -c -
    tar -czf mobile.tar.gz -C mobile .
    sha256sum split1.img k2.img mobile.tar.gz mobile/RELEASE.sha256 build-id.txt \
        inputs.sha256 modules.sha256 proxy-sources.txt source.commit > SHA256SUMS
    sha256sum --strict --quiet -c SHA256SUMS
    cat build-id.txt mobile/packages.tsv
)
