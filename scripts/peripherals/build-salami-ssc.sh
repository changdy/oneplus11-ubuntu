#!/usr/bin/env bash
# Build the temporary PHB110 FastRPC file server and verify the ARM64 SSC client.
set -euo pipefail
if (( $# != 4 )); then
    echo "Usage: $0 HEXAGONRPC_GIT LIBSSC_DEB_DIR ARM64_ROOTFS NEW_OUTPUT" >&2
    exit 2
fi
umask 077
source_tree=$(realpath -e "$1")
packages=$(realpath -e "$2")
root=$(realpath -e "$3")
out=$(realpath -m "$4")
repo=$(cd "$(dirname "$0")/../.." && pwd)
rev=40e50412812adce9dddc2be9a4510ebce05eef89
mkdir "$out"
mkdir "$out"/{src,stage,bin}
git -C "$source_tree" archive "$rev" | tar -x -C "$out/src"
(
    cd "$packages"
    sha256sum -c --strict - <<'SHA'
b1c2b9c0a3232f2b79b0fb7fbf517283c5c36d5662bb95974752ea4b82f592a8  libssc-bin_0.4.4-2.1_arm64.deb
a05d3fb33323183b847e9264f57485b278fbc42f9854119edfdcd20db1b589d0  libssc2_0.4.4-2.1_arm64.deb
SHA
    for name in libssc-bin libssc2; do
        dpkg-deb -x "${name}_0.4.4-2.1_arm64.deb" "$out/stage"
    done
)
cd "$out/src"
patch --batch --fuzz=0 -p1 < "$repo/patches/hexagonrpc-salami-odm.patch"
cc=(aarch64-linux-gnu-gcc -static -O2 -Iinclude)
# The static daemon cannot use stdbuf. Flush the trace even on early termination.
sed -i '/^int main(/,/^{/ { /^{$/a\    setvbuf(stdout, NULL, _IOLBF, 0);
}' hexagonrpcd/rpcd.c
grep -q 'setvbuf(stdout' hexagonrpcd/rpcd.c
daemon_sources=(
    hexagonrpcd/{apps_mem,apps_std,hexagonfs,hexagonfs_mapped,hexagonfs_plat_subtype_name,hexagonfs_virt_dir,iobuffer,listener,localctl,rpcd,rpcd_builder}.c
    hexagonrpcd/interface/{adsp_default_listener,adsp_listener,apps_mem,apps_std}.c
    libhexagonrpc/{error,handle,hexagonrpc,session}.c libhexagonrpc/interface/remotectl.c
)
"${cc[@]}" -std=gnu17 -pthread -DHEXAGONRPC_VERBOSE "${daemon_sources[@]}" -o "$out/bin/hexagonrpcd"
"${cc[@]}" tests/test_iobuffer.c hexagonrpcd/iobuffer.c -o test_iobuffer
"${cc[@]}" tests/test_hexagonfs.c hexagonrpcd/{hexagonfs,hexagonfs_mapped}.c -o test_hexagonfs
"${cc[@]}" tests/test_hexagonrpc.c libhexagonrpc/hexagonrpc.c -o test_hexagonrpc
qemu-aarch64-static ./test_iobuffer
qemu-aarch64-static ./test_hexagonfs tests/sample_file.txt
qemu-aarch64-static ./test_hexagonrpc
"${cc[@]}" -Ihexagonrpcd "$repo/scripts/probes/test-salami-ssc-vfs.c" \
    hexagonrpcd/{hexagonfs,hexagonfs_mapped,hexagonfs_plat_subtype_name,hexagonfs_virt_dir,rpcd_builder}.c \
    -o test_salami_ssc_vfs
mkdir -p fixture/{vendor/config,odm}
printf 'file=input=json.lst\nfile=config=/odm/etc/sensor/config\n' > fixture/vendor/sns_reg_config
printf 'qsh_ble.json\n' > fixture/vendor/config/json.lst
printf vendor > fixture/vendor/config/qsh_ble.json
printf odm > fixture/odm/qsh_ble.json
touch -d @1750315881 fixture/vendor/config/qsh_ble.json
touch -d @1750319091 fixture/odm/qsh_ble.json
python3 -IB "$repo/scripts/stage-salami-ssc-config.py" --separate-odm \
    fixture/vendor fixture/odm fixture/live/sensors
qemu-aarch64-static ./test_salami_ssc_vfs "$PWD/fixture/live"
python3 -IB "$repo/scripts/stage-salami-ssc-config.py" \
    fixture/vendor fixture/odm fixture/legacy/sensors
cmp fixture/odm/qsh_ble.json fixture/legacy/sensors/config/qsh_ble.json
grep -qx 'file=config=/vendor/etc/sensors/config' fixture/legacy/sensors/sns_reg.conf

# Compile a separate listener with a single, private generic channel.
patch --batch --fuzz=0 -p1 < "$repo/patches/hexagonrpc-salami-direct.patch"
direct_cc=("${cc[@]}" -std=gnu17 -Ihexagonrpcd -I"$repo/scripts/peripherals")
"${direct_cc[@]}" -pthread "${daemon_sources[@]}" \
    "$repo/scripts/peripherals/salami-ssc-direct.c" -o "$out/bin/salami-ssc-direct"
"${cc[@]}" -std=gnu17 -Ihexagonrpcd -ffunction-sections -fdata-sections -Wl,--gc-sections \
    "$repo/scripts/probes/test-salami-ssc-direct.c" -o test_salami_ssc_direct
qemu-aarch64-static ./test_salami_ssc_direct

# Test actual reads through the same patched filesystem as the direct worker.
"${direct_cc[@]}" -DTEST_SSC_READS "$repo/scripts/probes/test-salami-ssc-vfs.c" \
    hexagonrpcd/{hexagonfs,hexagonfs_mapped,hexagonfs_plat_subtype_name,hexagonfs_virt_dir,rpcd_builder}.c \
    -o test_salami_ssc_reads
groups=fixture/live/sensors/persist/registry
mkdir -p "$groups"
for name in sns_reg_config sns_irq dae sns_cm default_sensors alsps_platform.config cct_rear_platform.config unknown; do
    printf fixture > "$groups/$name"
done
SALAMI_SSC_SURVEY=1 qemu-aarch64-static ./test_salami_ssc_reads "$PWD/fixture/live" 2> reads.log
for tag in vendor_config registry_index sns_irq dae sns_cm default_sensors alsps_platform.config cct_rear_platform.config; do
    test "$(grep -Fc "SSC direct file_read $tag boottime=" reads.log)" = 1
done
test "$(wc -l < reads.log)" = 8
echo 'First reads of eight allowlisted files verified'

cd "$out"
install -m 755 stage/usr/bin/ssccli bin/
install -m 644 stage/usr/lib/aarch64-linux-gnu/libssc.so.2 bin/
qemu-aarch64-static -L "$root" -E LD_LIBRARY_PATH="$out/bin" bin/ssccli --version
PYTHONHOME="$root/usr" qemu-aarch64-static -L "$root" "$root/usr/bin/python3" -B \
    "$repo/scripts/probes/test-salami-light.py"
install -m 755 "$repo/scripts/probes/check-salami-light.py" bin/
install -m 755 "$repo/scripts/stage-salami-ssc-config.py" \
    "$repo/scripts/peripherals/"{stage-salami-ssc-live.py,run-salami-light.sh} bin/
PYTHONHOME="$root/usr" qemu-aarch64-static -L "$root" "$root/usr/bin/python3" -B \
    "$repo/scripts/probes/test-salami-ssc-once.py"
bash -n "$repo/scripts/peripherals/run-salami-ssc-once.sh"
install -m 755 "$repo/scripts/peripherals/"run-salami-ssc-once.{py,sh} bin/
# Review separately. Never enable a service as part of a build.
install -m 644 "$repo/config/salami-ssc-once.service" .
install -m 644 "$repo/config/"{salami-ssc-display.service,90-salami-ssc-display.conf} bin/
# Reuse the board's verified liblp reader. Exclude all firmware installation code.
reader="$repo/references/oneplus11-mainline-linux/rootfs/salami-device/usr/lib/salami/import-gpu-firmware"
echo "204a8736a20a547313b4df542975b1c617d5cd036c431f2031ed26141c49672c  $reader" | sha256sum -c -
sed -e '/^def copy_missing_from_mount/,$d' \
    -e 's/read_vendor_table(source)/read_stock_table(source, label)/' \
    -e 's/== b"vendor_a"/== label.encode("ascii")/' \
    -e 's/vendor_a/stock/g' "$reader" > bin/stock-table.py
grep -q '== label.encode("ascii")' bin/stock-table.py
PYTHONHOME="$root/usr" qemu-aarch64-static -L "$root" "$root/usr/bin/python3" -B \
    bin/stage-salami-ssc-live.py --self-test
sha256sum bin/* > SHA256SUMS
tar -czf ssc-tools.tar.gz bin SHA256SUMS
sha256sum ssc-tools.tar.gz
