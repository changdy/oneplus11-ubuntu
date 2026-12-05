#!/bin/sh
# Diagnostic only. The caller passes the bound Salami DWC3 controller.
set -eu

power=${1:?DWC3 controller sysfs path}/power
before=$(cat "$power/control" 2>/dev/null || printf unknown)
before_status=$(cat "$power/runtime_status" 2>/dev/null || printf unknown)
if ! (printf 'on\n' > "$power/control") 2>/dev/null; then
    echo 'salami: could not set DWC3 power/control=on'
    exit 1
fi
after=$(cat "$power/control" 2>/dev/null || printf unknown)
after_status=$(cat "$power/runtime_status" 2>/dev/null || printf unknown)
printf 'salami: DWC3 runtime PM: control=%s status=%s -> control=%s status=%s\n' \
    "$before" "$before_status" "$after" "$after_status"
[ "$after" = on ] && [ "$after_status" = active ]
