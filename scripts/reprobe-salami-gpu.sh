#!/bin/sh
set -eu

platform=/sys/bus/platform
iommu=$platform/devices/3da0000.iommu
gpu=$platform/devices/3d00000.gpu

if ! tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami; then
    exit 0
fi

# On some ColorOS 15 starts the GPU SMMU times out during the initial probe.
# Retry its probe after the external root and vendor firmware are available.
for attempt in 1 2 3; do
    if [ -L "$iommu/driver" ]; then
        break
    fi
    printf '%s\n' "${iommu##*/}" > "$platform/drivers_probe" || true
    if [ -L "$iommu/driver" ]; then
        break
    fi
    sleep 1
done
if [ ! -L "$iommu/driver" ]; then
    echo 'Salami GPU IOMMU is still unbound after reprobe' >&2
    exit 1
fi

if [ ! -L "$gpu/driver" ]; then
    modprobe msm
    if [ ! -L "$gpu/driver" ]; then
        printf '%s\n' "${gpu##*/}" > "$platform/drivers_probe"
    fi
fi
if [ ! -L "$gpu/driver" ]; then
    echo 'Salami Adreno GPU is still unbound after reprobe' >&2
    exit 1
fi
udevadm wait --timeout=5 /dev/dri/by-path/platform-3d00000.gpu-render
echo 'Salami GPU IOMMU and Adreno are bound'
