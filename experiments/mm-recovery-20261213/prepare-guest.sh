#!/bin/bash
set -euo pipefail
if [[ $1 != --private ]]; then exec unshare -m --propagation private bash "$0" --private; fi
umask 077
lab=/opt/salami-build/mm-recovery-20261213
mkdir -m 0700 "$lab"
d=$lab/guest
test "$(realpath "$lab")" = "$lab"
test "$(stat -c %u:%a "$lab")" = 0:700
pkg=../build/phb110-pretrial-20261212-2330
(cd "$pkg"; sha256sum --strict -c SHA256SUMS)
echo "78b0a08f8445b6518224a33b076db33a68414ae60b861305684bf45a318736a7  $pkg/rootfs.tar.zst.age" | sha256sum -c -
mkdir "$d"
truncate -s 6G "$lab/control.ext4"
mke2fs -q -t ext4 -b 4096 -E lazy_itable_init=0,lazy_journal_init=0 "$lab/control.ext4"
mount -o loop,nosuid,nodev "$lab/control.ext4" "$d"
trap 'umount "$d"' EXIT
mountpoint -q "$d"
age -d -i "${SALAMI_RECOVERY_IDENTITY:?provide a private identity file}" "$pkg/rootfs.tar.zst.age" | zstd -dc | tar -xp --numeric-owner --same-owner --acls --xattrs --xattrs-include='*' --file=- -C "$d"
(cd "$d"; sha256sum --strict -c usr/local/lib/salami-iris-boot/SHA256SUMS; cat etc/salami-userdata-build; sha256sum var/lib/dpkg/status)
umount "$d"
trap - EXIT
e2fsck -fn "$lab/control.ext4"
