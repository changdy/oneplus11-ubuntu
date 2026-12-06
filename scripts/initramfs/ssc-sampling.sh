#!/bin/sh

light_samples() {
    awk '/^Light sensor measurement: [0-9]+\.[0-9]+ Lux$/ { print }' "$runtime/light.txt"
}

light_phase() {
    phase=$1
    first=$2
    last=$3
    if [ "$last" -le "$first" ]; then
        record "$phase returned no new lux event"
        return 1
    fi
    record "$phase recorded $((last - first)) lux event(s)"
    light_samples | awk -v first="$first" -v last="$last" 'NR > first && NR <= last' >> "$evidence"
}

torch_off() {
    [ "$torch_owned" -eq 1 ] || return 0
    if printf '0\n' > "$led" && [ "$(cat "$led")" = 0 ]; then
        torch_owned=0
        record 'torch returned to off'
        return 0
    fi
    record 'torch did not return to off'
    return 1
}

torch_fault_free() {
    fault_path=${led%/*}/flash_fault
    [ -e "$fault_path" ] || return 0
    if ! faults=$(cat "$fault_path"); then
        record "$1 could not read flash fault status"
        return 1
    fi
    [ -n "$faults" ] || return 0
    record "$1 reported flash fault: $faults"
    return 1
}

measure_acceleration() {
    (exec_ssc_cli accelerometer 8 10) > "$runtime/acceleration.txt" 2>> "$runtime/ssccli-errors.log" || :
    if grep -E '^Accelerometer sensor measurement: X=-?[0-9]+\.[0-9]+ Y=-?[0-9]+\.[0-9]+ Z=-?[0-9]+\.[0-9]+ m/s' \
        "$runtime/acceleration.txt" > "$runtime/valid-acceleration.txt"; then
        record 'acceleration received three-axis samples'
        head -n 12 "$runtime/valid-acceleration.txt" >> "$evidence"
        return 0
    fi
    record 'acceleration returned no three-axis sample'
    return 1
}

measure_light() {
    for candidate in /sys/class/leds/white:flash/brightness /sys/class/leds/white:flash-0/brightness; do
        if [ -w "$candidate" ]; then
            led=$candidate
            break
        fi
    done
    initial_phase=light-initial
    if [ -n "$led" ] && [ "$(cat "$led")" = 0 ]; then
        initial_phase=torch-off-before
    fi
    (exec_ssc_cli light 24 26) > "$runtime/light.txt" 2>> "$runtime/ssccli-errors.log" &
    light_client=$!

    before=0
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        before=$(light_samples | wc -l)
        [ "$before" -eq 0 ] || break
        kill -0 "$light_client" 2>/dev/null || break
        sleep 0.5
    done
    light_phase "$initial_phase" 0 "$before" || return 1

    if [ "$initial_phase" != torch-off-before ] || [ "$(cat "$led")" != 0 ]; then
        record 'torch pulse skipped because LED was unavailable or already active'
        return 0
    fi
    if ! torch_fault_free torch-off-before; then
        record 'torch pulse skipped due to flash fault status'
        return 0
    fi
    kill -0 "$light_client" 2>/dev/null || { record 'light subscription ended before the torch pulse'; return 1; }

    before=$(light_samples | wc -l)
    torch_owned=1
    if ! printf '1\n' > "$led" || [ "$(cat "$led")" != 1 ]; then
        record 'torch minimum setting did not read back'
        return 1
    fi
    if ! torch_fault_free torch-on; then
        torch_off || return 1
        record 'torch contrast invalid due to flash fault status'
        return 0
    fi
    record 'torch set to minimum for two seconds'
    sleep 2
    during=$(light_samples | wc -l)
    pulse_ok=1
    torch_fault_free torch-on || pulse_ok=0
    torch_off || return 1
    torch_fault_free torch-off-after || pulse_ok=0
    if [ "$pulse_ok" -eq 0 ]; then
        record 'torch contrast invalid due to flash fault status'
        return 0
    fi
    light_phase torch-on "$before" "$during" || :

    # Keep the full recovery window so a queued sample cannot hide a later change.
    sleep 5
    after=$(light_samples | wc -l)
    light_phase torch-off-after "$during" "$after" || :
    if [ "$during" -le "$before" ] || [ "$after" -le "$during" ]; then
        record 'torch contrast incomplete; light subscription delivered the initial lux sample'
    fi
}
