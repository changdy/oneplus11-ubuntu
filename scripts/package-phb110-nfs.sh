#!/usr/bin/env bash
# Offline userspace server for installed PHB110 kernels without NFSD.
set -euo pipefail
[[ $EUID == 0 && $# == 2 ]] || {
    echo "Usage as root: $0 ARM64_PHOSH_ROOTFS NEW_OUTPUT" >&2
    exit 2
}
root=$(realpath -e "$1")
out=$(realpath -m "$2")
[[ $root != / && -f $root/etc/salami-phosh-release && ! -L $root/tmp ]]
grep -Fxq VERSION_CODENAME=resolute "$root/etc/os-release"
[[ $(chroot "$root" dpkg --print-architecture) == arm64 ]]
mkdir "$out"
stage=$(mktemp -d "$root/tmp/nfs.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
packages=(nfs-ganesha nfs-ganesha-vfs libntirpc6.3 libnfsidmap1 nfs-common rpcbind keyutils
          libevent-core-2.1-7t64 liburcu8t64)
chroot "$root" chown _apt "/tmp/${stage##*/}"
chroot "$root" bash -ec 'cd "$1"; shift; apt-get download "$@"' bash "/tmp/${stage##*/}" "${packages[@]}"
mkdir "$out/packages"
cp "$stage"/*.deb "$out/packages/"
git -C "$(dirname "$0")" rev-parse HEAD > "$out/source.commit"
cd "$out"
for deb in packages/*.deb; do
    dpkg-deb --show --showformat='${Package}\t${Version}\t${Architecture}\n' "$deb"
done > packages.tsv
diff -u <(printf '%s\n' "${packages[@]}" | sort) <(cut -f1 packages.tsv | sort)
awk -F '\t' '$3 != "arm64" {exit 1}' packages.tsv
sha256sum packages/*.deb source.commit packages.tsv > SHA256SUMS
tar -czf phb110-nfs.tar.gz SHA256SUMS packages packages.tsv source.commit
sha256sum phb110-nfs.tar.gz > phb110-nfs.tar.gz.sha256
