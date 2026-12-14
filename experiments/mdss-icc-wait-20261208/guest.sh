# Runs only inside the diskless QEMU machine.
variant=$(tr -d '\000' </proc/device-tree/salami-test-driver)
test "$board" = salami
module=/lib/modules/$(uname -r)/kernel/drivers/gpu/drm/msm/msm.ko
case $variant in
    control) digest=5e61b3bd1613e95b42321c6ddcc0ddad3eada4dd8e0305256d68ddc73146b83d; cp /bin/control-msm.ko "$module"; idle=suspended; gated=yes ;;
    candidate) digest=e9e4b23d8e6fb9832b3d266790243bdf114ff8b7c6a23ad8a912029089d1dd7f; idle=active; gated=no ;;
    *) exit 1 ;;
esac
echo "$digest  $module" | sha256sum -c -
test ! -e /sys/module/msm
insmod /bin/pm-sleep-clock.ko
insmod /bin/pm-idle-icc.ko
insmod /bin/storage-client.ko
parent=/sys/bus/platform/devices/7f024000.display-subsystem
gate=/sys/bus/platform/devices/mdss-idle-interconnect/defer
storage=/sys/bus/platform/devices/independent-storage-client/request
counts=/sys/bus/platform/devices/independent-storage-interconnect/votes
test -w "$gate" && test -w "$storage"

display_child() {
    set -- /sys/bus/platform/drivers/salami-idle-child/*:display-client
    test "$#" = 1 && test -L "$1" && echo "$1"
}

await_value() {
    n=0
    until [ "$(cat "$1")" = "$2" ]; do
        n=$((n+1)); test "$n" -lt 100 || return 1; sleep 0.025
    done
}

attempt() {
    phase=$1; path=$2; expected=$3
    read -r before rest <"$counts"
    echo "$path" >"$gate"
    if [ "$phase" = first-activation ]; then
        # Probing the child can already wake its parent. Install the gate before either driver binds.
        (modprobe msm && insmod /bin/pm-idle-child.ko && client=$(display_child) && echo on >"$client/power/control") &
    else
        echo on >"$child/power/control" &
    fi
    display_pid=$!
    if [ "$expected" = yes ]; then
        await_value "$gate" 3
        echo on >"$storage" & storage_pid=$!
        n=0
        until grep -Fq icc_set_bw /proc/$storage_pid/stack; do
            n=$((n+1)); test "$n" -lt 80; sleep 0.025
        done
        grep -F icc_set_bw /proc/$storage_pid/stack
        holder=$(grep -sl 'idle_set_bw' /proc/[0-9]*/stack | head -n 1)
        test -n "$holder" && grep -F idle_set_bw "$holder"
        read -r observed rest <"$counts"; test "$observed" -eq "$before"
        test "$(cat "$gate")" = 3
        echo "WAIT_TEST $variant $phase $path storage-completed-before-release=no"
        echo release >"$gate"
        wait "$display_pid" && wait "$storage_pid"
    else
        wait "$display_pid"
        echo on >"$storage"
        read -r observed rest <"$counts"; test "$observed" -eq $((before + 1))
        case $path in memory) unused=1;; registers) unused=2;; esac
        test "$(cat "$gate")" = "$unused"
        echo "WAIT_TEST $variant $phase $path storage-completed-before-release=yes"
        echo release >"$gate"
    fi
    child=$(display_child)
    test "$(cat "$parent/power/control")" = auto
    await_value "$gate" 0
    await_value "$child/power/runtime_status" active
    read -r after peak rest <"$counts"; test "$after" -eq $((before + 1)) && test "$peak" = 1234
    echo off >"$storage"
    echo auto >"$child/power/control"
    await_value "$child/power/runtime_status" suspended
    await_value "$parent/power/runtime_status" "$idle"
}

attempt first-activation memory yes
attempt after-blank memory "$gated"
attempt after-blank registers "$gated"
echo "ICC_WAIT_QEMU_PASS $variant module=$digest"
