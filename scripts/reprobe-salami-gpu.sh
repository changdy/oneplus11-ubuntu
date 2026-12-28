#!/bin/sh
set -eu

platform=${SALAMI_PLATFORM_DIR:-/sys/bus/platform}
compatible_file=${SALAMI_COMPATIBLE_FILE:-/sys/firmware/devicetree/base/compatible}
render_node=${SALAMI_GPU_RENDER_NODE:-/dev/dri/by-path/platform-3d00000.gpu-render}
wait_secs=${SALAMI_GPU_WAIT_SECS:-3}
sleep_secs=${SALAMI_GPU_SLEEP_SECS:-1}
iommu=$platform/devices/3da0000.iommu
gpu=$platform/devices/3d00000.gpu

if ! tr '\000' '\n' < "$compatible_file" | grep -Fxq oneplus,salami; then
    exit 0
fi

# On some ColorOS 15 starts the GPU SMMU times out during the initial probe.
# Retry its probe after the root filesystem and vendor firmware are available.
for attempt in 1 2 3 4 5 6 7 8 9 10; do
    if [ -L "$iommu/driver" ]; then
        break
    fi
    printf '%s\n' "${iommu##*/}" > "$platform/drivers_probe" 2>/dev/null || true
    if [ -L "$iommu/driver" ]; then
        break
    fi
    sleep "$sleep_secs"
done
if [ ! -L "$iommu/driver" ]; then
    echo 'Salami GPU IOMMU is still unbound after reprobe' >&2
    exit 1
fi

# If Adreno was mid-probe before SMMU bound, that first probe can fail and
# unbind a few seconds later while we are waiting for the render node. Loop
# until both the GPU driver is bound and its udev render node is ready.
modprobe msm 2>/dev/null || true
for attempt in 1 2 3 4 5 6 7 8 9 10; do
    if [ ! -L "$gpu/driver" ]; then
        printf '%s\n' "${gpu##*/}" > "$platform/drivers_probe" 2>/dev/null || true
    fi
    if [ -L "$gpu/driver" ]; then
        if udevadm wait --timeout="$wait_secs" "$render_node" >/dev/null 2>&1 &&
            [ -L "$gpu/driver" ] && [ -e "$render_node" ]; then
            echo 'Salami GPU IOMMU and Adreno are bound'
            exit 0
        fi
    fi
    sleep "$sleep_secs"
done

if [ ! -L "$gpu/driver" ]; then
    echo 'Salami Adreno GPU is still unbound after reprobe' >&2
else
    echo "Salami Adreno render node $render_node did not appear after reprobe" >&2
fi
exit 1
