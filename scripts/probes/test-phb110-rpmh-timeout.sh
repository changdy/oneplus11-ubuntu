#!/usr/bin/env bash
# Compile the actual trial's timeout handlers. Only the peripherals are mocked.
set -euo pipefail
[[ $# == 1 ]] || { echo "Usage: $0 IRQ_TRIAL" >&2; exit 2; }
src=$1/kernel-upper/drivers/soc/qcom/rpmh-rsc.c
obj=$(mktemp -d)
trap 'rm -f "$obj/rsc.h" "$obj/test"; rmdir "$obj"' EXIT
sed -n -e '/^#define CMD_STATUS_\(ISSUED\|COMPL\)/p' \
    -e '/^static bool salami_mm_guard_enabled(/,/^}/p' \
    -e '/^static u32 salami_find_unacked_mm(/,/^}/p' \
    -e '/^static int salami_irq_state(/,/^}/p' \
    -e '/^static void salami_irq_snapshot(/,/^}/p' \
    -e '/^void rpmh_rsc_batch_timeout(/,/^}/p' "$src" > "$obj/rsc.h"
aarch64-linux-gnu-gcc -Wall -Werror -O2 -static -I"$obj" \
    "$(dirname "$0")/phb110-rpmh-timeout.c" -o "$obj/test"
qemu-aarch64-static "$obj/test"
