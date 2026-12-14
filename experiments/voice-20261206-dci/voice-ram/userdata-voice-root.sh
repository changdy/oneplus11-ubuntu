# Sourced after ufs-trial-init has identified and write-protected all six LUNs.
[ "$state" = stock ] || diagnostics "VOICE-RAM REJECT userdata requires stock GPT"
disk=$(cat /run/luns/0)
partition=
for entry in "/sys/block/$disk"/*/partition; do
    [ -r "$entry" ] && [ "$(cat "$entry")" = 14 ] || continue
    partition=${entry%/partition}
done
[ -n "$partition" ] && grep -Fxq PARTNAME=userdata "$partition/uevent" &&
    [ "$(cat "$partition/start")" = "$((4234843 * 8))" ] || diagnostics "VOICE-RAM REJECT userdata identity"
root=/dev/${partition##*/}
[ "$(blockdev --getsize64 "$root")" = 489791553536 ] &&
    [ "$(blockdev --getro "$root")" = 1 ] || diagnostics "VOICE-RAM REJECT userdata geometry or protection"

trial=/run/salami-voice-ram
mkdir -p "$trial/lower" "$trial/upper" "$trial/work" /newroot
mount -t ext4 -o ro,noload "$root" "$trial/lower" || diagnostics "VOICE-RAM REJECT ext4"
cmp /etc/voice-base-build "$trial/lower/etc/salami-userdata-build" &&
    [ -x "$trial/lower/sbin/init" ] || diagnostics "VOICE-RAM REJECT installed Ubuntu build"
(cd /voice-payload && sha256sum -c SHA256SUMS) || diagnostics "VOICE-RAM REJECT payload checksum"
tar -xf /voice-payload/upper.tar -C "$trial/upper" || diagnostics "VOICE-RAM REJECT payload extraction"
insmod /bin/overlay.ko || diagnostics "VOICE-RAM REJECT overlay module"
mount -t overlay -o "lowerdir=$trial/lower,upperdir=$trial/upper,workdir=$trial/work" overlay /newroot ||
    diagnostics "VOICE-RAM REJECT overlay mount"
[ "$(blockdev --getro "$root")" = 1 ] || diagnostics "VOICE-RAM REJECT lower lost protection"
cp /etc/build-id "$trial/boot-id"
report "VOICE-RAM ACCEPT $root ro,noload with tmpfs upper"
for point in dev proc sys run; do
    mount --move "/$point" "/newroot/$point" || diagnostics "VOICE-RAM REJECT moving $point"
done
kill "$timer" || :
exec switch_root /newroot /sbin/init
