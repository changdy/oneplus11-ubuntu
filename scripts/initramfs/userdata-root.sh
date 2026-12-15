# Sourced only by userdata builds after all six disks and their partitions are read-only.
[ "$state" = stock ] || diagnostics "REJECT userdata requires exact original GPT"
disk=$(cat /run/luns/0)
part=
for entry in "/sys/block/$disk"/*/partition; do
    [ -e "$entry" ] && [ "$(cat "$entry")" = 14 ] || continue
    part=${entry%/partition}
done
[ -n "$part" ] && grep -Fxq PARTNAME=userdata "$part/uevent" &&
    [ "$(cat "$part/start")" = "$((4234843 * 8))" ] || diagnostics "REJECT userdata identity"
root=/dev/${part##*/}
[ "$(blockdev --getsize64 "$root")" = 489791553536 ] &&
    [ "$(blockdev --getro "$root")" = 1 ] || diagnostics "REJECT userdata geometry or protection"

enable_userdata() {
    blockdev --setrw "/dev/$disk" && blockdev --setrw "$root" || diagnostics "REJECT userdata write access"
    for entry in "/sys/block/$disk"/*/partition; do
        [ -e "$entry" ] || continue
        sibling=${entry%/partition}
        [ "$sibling" = "$part" ] && continue
        [ "$(blockdev --getro "/dev/${sibling##*/}")" = 1 ] || diagnostics "REJECT writable sibling"
    done
}

if [ -f /bin/install-userdata ]; then
    . /bin/install-userdata
    diagnostics "REJECT installer returned"
fi

userdata_ready() {
    marker=/newroot/etc/salami-userdata-build
    [ -f "$marker" ] && [ "$(readlink -f "$marker")" = "$marker" ] &&
        cmp /etc/build-id "$marker" && valid_init /newroot
}
mkdir -p /newroot
mount -t ext4 -o ro,noload "$root" /newroot || diagnostics "REJECT userdata filesystem"
userdata_ready || diagnostics "REJECT userdata root marker"
umount /newroot
enable_userdata
mount -t ext4 -o rw,errors=remount-ro "$root" /newroot || diagnostics "REJECT userdata mount"
if ! userdata_ready; then
    umount /newroot || diagnostics "REJECT userdata unmount"
    diagnostics "REJECT userdata root after journal replay"
fi
report "START Ubuntu on $root read-write; physical LUN 0 partition 14"
for m in dev proc sys run; do mount --move "/$m" "/newroot/$m"; done
kill "$timer" || :
exec switch_root /newroot /sbin/init
