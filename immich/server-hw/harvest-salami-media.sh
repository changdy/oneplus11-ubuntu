#!/usr/bin/env bash
# Harvest the isolated Ubuntu 26.04 +salami1 FFmpeg 8.0.1 + Mesa 26.2.4 Turnip Vulkan
# runtime closure from a PHB110 host into salami-media.tar for Docker builds.
set -euo pipefail

OUT_TAR="${1:?usage: $0 /path/to/salami-media.tar}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/bin" "$STAGE/lib/aarch64-linux-gnu"

cp -a /usr/bin/ffmpeg /usr/bin/ffprobe "$STAGE/bin/"

copy_lib() {
  local src="$1"
  [ -e "$src" ] || return 0
  local real
  real="$(readlink -f "$src")"
  local base
  base="$(basename "$src")"
  local rbase
  rbase="$(basename "$real")"
  cp -f "$real" "$STAGE/lib/aarch64-linux-gnu/$rbase"
  if [ "$base" != "$rbase" ] && [ ! -e "$STAGE/lib/aarch64-linux-gnu/$base" ]; then
    ln -sf "$rbase" "$STAGE/lib/aarch64-linux-gnu/$base"
  fi
}

collect_deps() {
  local target="$1"
  ldd "$target" 2>/dev/null | awk '
    /=> \// { print $3 }
    /^\t\// { print $1 }
  ' | while IFS= read -r lib; do
    copy_lib "$lib"
  done
}

# Dynamic loader (ld-linux-aarch64.so.1)
LOADER="$(readlink -f /lib/ld-linux-aarch64.so.1)"
cp -f "$LOADER" "$STAGE/lib/ld-linux-aarch64.so.1"
chmod 0755 "$STAGE/lib/ld-linux-aarch64.so.1"

# Collect FFmpeg, ffprobe, and Turnip Freedreno Vulkan ICD closures
collect_deps /usr/bin/ffmpeg
collect_deps /usr/bin/ffprobe

TURNIP="$(readlink -f /usr/lib/aarch64-linux-gnu/libvulkan_freedreno.so)"
copy_lib "$TURNIP"
if [ "$(basename "$TURNIP")" != "libvulkan_freedreno.so" ]; then
  ln -sf "$(basename "$TURNIP")" "$STAGE/lib/aarch64-linux-gnu/libvulkan_freedreno.so"
fi
collect_deps "$TURNIP"

# Extra dlopen'd libs sometimes missed by ldd (libvulkan loader, libplacebo, libzimg)
for extra in \
  /usr/lib/aarch64-linux-gnu/libvulkan.so.1 \
  /usr/lib/aarch64-linux-gnu/libnss_files.so.2 \
  /usr/lib/aarch64-linux-gnu/libnss_dns.so.2 \
  /usr/lib/aarch64-linux-gnu/libresolv.so.2 \
  /usr/lib/aarch64-linux-gnu/libgcc_s.so.1 \
  /usr/lib/aarch64-linux-gnu/libstdc++.so.6
do
  [ -e "$extra" ] && copy_lib "$extra"
done

# Custom Vulkan ICD pointing directly to isolated Turnip Freedreno driver
cat > "$STAGE/freedreno_icd.json" <<'JSON'
{
    "ICD": {
        "api_version": "1.4.354",
        "library_path": "/opt/salami-media/lib/aarch64-linux-gnu/libvulkan_freedreno.so"
    },
    "file_format_version": "1.0.1"
}
JSON

# Record exact host package versions & hashes for reproducibility
{
  echo "harvested_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  dpkg-query -W -f='${Package}=${Version}\n' \
    ffmpeg libavcodec62 libavdevice62 libavfilter11 libavformat62 libavutil60 \
    libplacebo360 libvulkan1 mesa-vulkan-drivers libc6 2>/dev/null || true
} > "$STAGE/MANIFEST.txt"

tar -C "$STAGE" -cf "$OUT_TAR" .
ls -lh "$OUT_TAR"
