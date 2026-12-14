#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "Usage: $0 ARM64_GUEST_IMAGE ARM64_STATIC_BUSYBOX NEW_OUTPUT" >&2
    exit 2
fi

mkdir "$3"
out=$(realpath "$3")
scratch=$(mktemp -d)
trap 'rm -r -- "$scratch"' EXIT

cp "$1" "$out/guest-Image"
cp "$2" "$scratch/busybox"
cat > "$scratch/kvm-init" <<'EOF'
#!/busybox sh
arch=$(/busybox uname -m)
if [ "$arch" = aarch64 ]; then
    printf 'SALAMI_KVM_GUEST_READY %s\n' "$arch"
fi
exec /busybox poweroff -f
EOF
chmod 0755 "$scratch/kvm-init"
(
    cd "$scratch"
    printf '%s\0' kvm-init busybox |
        cpio --null --create --format=newc --quiet | gzip -n
) > "$out/guest-initramfs.cpio.gz"
(
    cd "$out"
    file guest-Image "$scratch/busybox"
    sha256sum guest-Image guest-initramfs.cpio.gz > SHA256SUMS
)
