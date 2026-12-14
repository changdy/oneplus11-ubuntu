# Included in the field observer only for the owner-attended driver RAM trial.
mdss_centiseconds() {
    read -r up rest </proc/uptime
    sec=${up%.*}; frac=${up#*.}
    echo "$((sec*100 + 1$frac - 100))"
}

system_sleep_counts() {
    read -r successes <"$1/success" && read -r failures <"$1/fail" &&
        printf '%s/%s\n' "$successes" "$failures"
}

observe_long_blank() (
    # The trial's normal return is fixed at kernel uptime 180 s. Start waking
    # by 169 s so the panel and touch can be observed before the timer expires.
    bl_power=$1
    modem_state=$3
    sleep_stats=$4
    [ "$(mdss_centiseconds)" -le 6500 ] || { echo 'LONG_BLANK_SKIP greeter ready too late'; exit 1; }
    [ "$(cat "$modem_state")" = running ] || { echo 'LONG_BLANK_SKIP modem is not running'; exit 1; }
    [ "$(cat "$mdss/power/control")" = auto ] && [ "$(cat "$mdss/power/runtime_status")" = active ] &&
        [ "$(cat "$bl_power")" = 0 ] || { echo 'LONG_BLANK_SKIP display has not reached its initial active state'; exit 1; }
    suspended=$(cat "$mdss/power/runtime_suspended_time") || exit 1
    sleep_counts=$(system_sleep_counts "$sleep_stats") || { echo 'LONG_BLANK_SKIP system sleep counters unavailable'; exit 1; }
    : > "$2" || exit 1
    # A failed D-Bus reply can still have changed display state.
    trap 'display_property set-property i 0 >/dev/null 2>&1 || :' EXIT
    trap 'exit 1' HUP INT TERM
    display_property set-property i 3 || { echo 'LONG_BLANK_FAIL display-off request'; exit 1; }
    confirmed_by=$(( $(mdss_centiseconds) + 400 ))
    while [ "$(cat "$bl_power")" != 4 ]; do
        [ "$(mdss_centiseconds)" -lt "$confirmed_by" ] || { echo 'LONG_BLANK_FAIL backlight did not turn off'; exit 1; }
        sleep 1
    done
    [ "$(display_property get-property)" = 'i 3' ] || { echo 'LONG_BLANK_FAIL compositor did not confirm off'; exit 1; }
    start=$(mdss_centiseconds)
    till=$((start+12000))
    [ "$till" -le 16900 ] || till=16900
    [ "$((till-start))" -ge 10000 ] || { echo 'LONG_BLANK_SKIP insufficient time before normal return'; exit 1; }
    echo "LONG_BLANK_BEGIN off_at_cs=$start wake_by_cs=$till suspended_ms=$suspended system_sleep=$sleep_counts"
    while :; do
        [ "$(cat "$bl_power")" = 4 ] || { echo 'LONG_BLANK_FAIL backlight woke during the requested interval'; exit 1; }
        [ "$(cat "$modem_state")" = running ] || { echo 'LONG_BLANK_FAIL modem left running state'; exit 1; }
        [ "$(system_sleep_counts "$sleep_stats")" = "$sleep_counts" ] || { echo 'LONG_BLANK_FAIL system sleep counters changed'; exit 1; }
        [ "$(cat "$mdss/power/runtime_status")" = active ] &&
            [ "$(cat "$mdss/power/runtime_suspended_time")" = "$suspended" ] ||
            { echo 'LONG_BLANK_FAIL MDSS runtime-suspended during the requested interval'; exit 1; }
        now=$(mdss_centiseconds)
        [ "$now" -lt "$till" ] || break
        sleep 1
    done
    [ "$now" -lt 17100 ] || { echo 'LONG_BLANK_FAIL observer resumed after its wake deadline'; exit 1; }
    display_property set-property i 0 || { echo 'LONG_BLANK_FAIL display-wake request'; exit 1; }
    [ "$(display_property get-property)" = 'i 0' ] || { echo 'LONG_BLANK_FAIL compositor did not confirm wake'; exit 1; }
    wake_by=$(( $(mdss_centiseconds) + 400 ))
    while [ "$(cat "$bl_power")" != 0 ]; do
        [ "$(mdss_centiseconds)" -lt "$wake_by" ] || { echo 'LONG_BLANK_FAIL backlight did not return'; exit 1; }
        sleep 1
    done
    [ "$(cat "$mdss/power/runtime_status")" = active ] &&
        [ "$(cat "$mdss/power/runtime_suspended_time")" = "$suspended" ] ||
        { echo 'LONG_BLANK_FAIL MDSS counters changed on wake'; exit 1; }
    [ "$(cat "$modem_state")" = running ] || { echo 'LONG_BLANK_FAIL modem left running state on wake'; exit 1; }
    [ "$(system_sleep_counts "$sleep_stats")" = "$sleep_counts" ] || { echo 'LONG_BLANK_FAIL system sleep counters changed on wake'; exit 1; }
    trap - EXIT HUP INT TERM
    echo "LONG_BLANK_SOFTWARE_PASS dark_cs=$((now-start)) suspended_ms=$suspended system_sleep=$sleep_counts backlight=0 mode=0 modem=running"
    echo 'Owner observation required for panel contents and touch.'
)
