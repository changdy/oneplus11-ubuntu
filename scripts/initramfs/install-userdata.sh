# The uploaded gzip stays in memory until its full digest matches the private build.
read -r compressed_bytes compressed_sha raw_bytes raw_sha </etc/userdata-payload
mkdir -p /run/upload
mount -t tmpfs -o mode=0700,size=1536m tmpfs /run/upload
report_network
touch /run/report-online
report "READY userdata $compressed_bytes $compressed_sha"
nc -l -p 8091 </dev/null > /run/upload/root.gz
[ "$(wc -c </run/upload/root.gz)" = "$compressed_bytes" ] &&
    printf '%s  /run/upload/root.gz\n' "$compressed_sha" | sha256sum -c - >/dev/null ||
    diagnostics "REJECT upload digest"
report "VERIFIED upload; writing only $root"
kill "$timer" || :
enable_userdata
# Ubuntu's zstd binary also decodes gzip. Large dd writes avoid tiny block I/O.
set -o pipefail
/lib/ld-linux-aarch64.so.1 --library-path /lib /bin/salami-decompress -dc /run/upload/root.gz |
    dd of="$root" bs=1M iflag=fullblock conv=fsync 2>/run/evidence/write-dd.txt || diagnostics "REJECT userdata write"
sync
blockdev --flushbufs "$root" || diagnostics "REJECT userdata flush"
blockdev --setro "$root" && blockdev --setro "/dev/$disk" || diagnostics "REJECT userdata relock"
report "WRITTEN userdata; flushed and read-only for full readback"
[ "$((raw_bytes % 1048576))" = 0 ] || diagnostics "REJECT userdata hash extent"
actual=$(dd if="$root" bs=1M count="$((raw_bytes / 1048576))" 2>/run/evidence/read-dd.txt | sha256sum) || diagnostics "REJECT userdata read"
[ "${actual%% *}" = "$raw_sha" ] || diagnostics "REJECT userdata readback"
report "VERIFIED userdata readback $raw_bytes $raw_sha"
sleep 20
if [ "$board" = qemu ]; then poweroff -f; else /bin/salami-fastboot; fi
