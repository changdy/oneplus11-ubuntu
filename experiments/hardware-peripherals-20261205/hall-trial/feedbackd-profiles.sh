set -euo pipefail

get_profile() {
    gdbus call --session --timeout 3 --dest org.sigxcpu.Feedback \
        --object-path /org/sigxcpu/Feedback --method org.freedesktop.DBus.Properties.Get \
        org.sigxcpu.Feedback Profile
}

device=${1:?evdev device}
get_profile
G_MESSAGES_DEBUG=all /usr/libexec/fbd-alert-slider &
slider=$!
trap 'kill "$slider" 2>/dev/null || :; wait "$slider" || :' EXIT
opened=
for attempt in {1..20}; do
    for fd in /proc/"$slider"/fd/*; do
        if [[ $(readlink "$fd" || :) == "$device" ]]; then
            opened=1
            break 2
        fi
    done
    kill -0 "$slider"
    sleep 0.25
done
test -n "$opened"
printf 'Packaged slider helper opened %s\n' "$device"
for step in '2 full' '0 silent' '1 quiet' '2 full'; do
    read -r position profile <<< "$step"
    printf '%s\n' "$position" > /sys/module/salami_hall_fixture/parameters/position
    match=
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        actual=$(get_profile)
        if [[ $actual == "(<'$profile'>,)" ]]; then
            match=1
            break
        fi
        sleep 0.3
    done
    if [[ -z $match ]]; then
        echo "Position $position did not select $profile, last D-Bus reply $actual" >&2
        exit 1
    fi
    printf 'Feedbackd slider position %s selected %s\n' "$position" "$profile"
done
