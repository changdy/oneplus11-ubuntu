# Sourced by ufs-trial-init after checking and write-protecting all six LUNs.
[ "$state" = stock ] || diagnostics "REJECT userdata requires original GPT"
disk=$(cat /run/luns/0)
partition=
for entry in "/sys/block/$disk"/*/partition; do
    [ -r "$entry" ] && [ "$(cat "$entry")" = 14 ] || continue
    partition=${entry%/partition}
done
[ -n "$partition" ] && grep -Fxq PARTNAME=userdata "$partition/uevent" &&
    [ "$(cat "$partition/start")" = "$((4234843 * 8))" ] || diagnostics "REJECT userdata identity"
root=/dev/${partition##*/}
[ "$(blockdev --getsize64 "$root")" = 489791553536 ] &&
    [ "$(blockdev --getro "$root")" = 1 ] || diagnostics "REJECT userdata geometry or protection"

trial=/run/salami-userdata-trial
mkdir -p "$trial/lower" "$trial/upper" "$trial/work" /newroot
mount -t ext4 -o ro,noload "$root" "$trial/lower" || diagnostics "REJECT userdata ext4"
cmp /etc/userdata-base-build "$trial/lower/etc/salami-userdata-build" &&
    valid_init "$trial/lower" || diagnostics "REJECT installed Ubuntu build"
if [ -e /overlay-payload/BASE-WORKER-SHA256 ]; then
    (cd "$trial/lower" && sha256sum -c /overlay-payload/BASE-WORKER-SHA256) ||
        diagnostics "REJECT installed GNOME session worker"
fi
(cd /overlay-payload && sha256sum -c SHA256SUMS) || diagnostics "REJECT overlay payload checksum"
tar -xf /overlay-payload/upper.tar -C "$trial/upper" || diagnostics "REJECT overlay payload extraction"
insmod /bin/overlay.ko || diagnostics "REJECT overlay module"
mount -t overlay -o "lowerdir=$trial/lower,upperdir=$trial/upper,workdir=$trial/work" overlay /newroot ||
    diagnostics "REJECT userdata overlay mount"
[ "$(blockdev --getro "$root")" = 1 ] || diagnostics "REJECT userdata write protection lost"
valid_init /newroot || diagnostics "REJECT userdata overlay init"
cp /etc/build-id "$trial/boot-id"
report "ACCEPT $root ro,noload with a RAM userdata overlay"
for point in dev proc sys run; do
    mount --move "/$point" "/newroot/$point" || diagnostics "REJECT moving $point"
done
kill "$timer" || :
exec switch_root /newroot /sbin/init
