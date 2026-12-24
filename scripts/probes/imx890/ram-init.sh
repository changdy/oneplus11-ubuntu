#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# RAM only. No root selector, user partition, or shell service.
# With /still-test, exports one RAW10 still per lens to the attached USB host.
set -eu
(
    /bin/busybox sleep 180
    echo SALAMI_CAMERA_RETURN_BOOTLOADER
    /bin/reboot-fastboot || /bin/busybox reboot -fn
) &
timer=$!
trap 'wait "$timer"; /bin/busybox reboot -fn' EXIT
export PATH=/bin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mount -t tmpfs tmpfs /run
tr '\000' '\n' < /proc/device-tree/compatible > /run/compatible
dir=/run/evidence
mkdir "$dir"
cp /build-id "$dir/build-id.txt"
echo starting > "$dir/status.txt"

load_camera() {
    loaded=
    while read -r file name; do
        echo "loading $name"
        insmod "/modules/$file" || return 1
        test -d "/sys/module/$name" || return 1
        loaded="$name $loaded"
    done < /modules/order
}

unload_camera() {
    for name in $loaded; do
        # Driver unbind resumes a suspended I2C client. Keep TITAN_TOP
        # available while the primary sensor enables MCLK2 for that resume.
        if [ "$name" = imx890 ] && [ -e /perf-test ]; then
            bus=15
            echo "unbinding imx890"
            with_cci "$primary_power" rmmod "$name" || return 1
        else
            rmmod "$name" || return 1
        fi
        test ! -d "/sys/module/$name" || return 1
    done
    echo "camera modules unloaded"
}

# CCI normally autosuspends after one second. Keep only the selected
# controller awake across the exposure steps and restore its original policy
# even if the capture exits with an error. This changes no persistent state.
with_cci() {
    power=$1
    shift
    previous=$(cat "$power/control") || return 5
    case "$previous" in auto|on) ;; *) return 5 ;; esac
    echo on > "$power/control" || return 5
    outcome=0
    if [ "$(cat "$power/runtime_status")" = active ]; then
        echo "cci=$bus active policy=$previous"
        "$@" || outcome=$?
    else
        outcome=5
    fi
    echo "$previous" > "$power/control" || return 5
    [ "$(cat "$power/control")" = "$previous" ] || return 5
    echo "cci=$bus restored=$previous"
    return "$outcome"
}

# CSID interrupts run on CPU0 in this uniprocessor-IRQ RAM environment.
# Keep the normal governor and all clock and thermal policies in place.
qos=/sys/devices/system/cpu/cpu0/power/pm_qos_resume_latency_us
with_latency() {
    limit=$1
    shift
    saved=$(cat "$qos") || return 7
    # Only change an unconstrained CPU. Sysfs uses 0 for no constraint.
    [ "$saved" = 0 ] || return 7
    case "$limit" in 0|100|1000) ;; *) return 7 ;; esac
    if [ "$limit" != 0 ]; then echo "$limit" > "$qos" || return 7; fi
    latency_rc=0
    if [ "$(cat "$qos")" = "$limit" ]; then
        echo "cpu0 latency_us=$limit"
        "$@" || latency_rc=$?
    else
        latency_rc=7
    fi
    if [ "$limit" != 0 ]; then echo "$saved" > "$qos" || return 7; fi
    [ "$(cat "$qos")" = "$saved" ] || return 7
    echo "cpu0 restored_us=$saved"
    return "$latency_rc"
}

if grep -Fxq linux,dummy-virt /run/compatible; then
    test ! -e /modules/id-adapter.ko
    test ! -e /modules/receiver.ko
    capture --selftest
    mkdir /run/mock-power
    bus=16
    echo auto > /run/mock-power/control
    echo active > /run/mock-power/runtime_status
    with_cci /run/mock-power true
    test "$(cat /run/mock-power/control)" = auto
    error=0
    with_cci /run/mock-power false || error=$?
    test "$error" = 1
    test "$(cat /run/mock-power/control)" = auto
    echo suspended > /run/mock-power/runtime_status
    error=0
    with_cci /run/mock-power true || error=$?
    test "$error" = 5
    test "$(cat /run/mock-power/control)" = auto
    echo 'PASS CCI policy restore after success, failure and inactive controller'
    primary_power=/run/mock-power
    echo active > "$primary_power/runtime_status"
    if [ -e /latency-test ]; then
        with_latency 0 true
        with_latency 1000 true
        error=0
        with_latency 100 false || error=$?
        test "$error" = 1
        test "$(cat "$qos")" = 0
        echo 'PASS CPU0 latency request and restore on success and error'
    fi
    load_camera
    if [ -e /perf-test ]; then
        flag=/sys/module/qcom_camss/parameters/salami_contig
        test "$(cat "$flag")" = N
        echo 1 > "$flag"
        test "$(cat "$flag")" = Y
        echo 0 > "$flag"
        test "$(cat "$flag")" = N
        for bin in /bin/capture-*; do "$bin" --selftest; done
        echo 'PASS RAM allocator selection and capture variants'
    fi
    unload_camera
    test "$(cat "$primary_power/control")" = auto
    ifconfig lo 127.0.0.1 up
    httpd -p 127.0.0.1:8080 -h "$dir"
    test "$(wget -qO- http://127.0.0.1:8080/build-id.txt)" = "$(cat /build-id)"
    if [ -f /still-test ]; then
        for lens in imx890 s5k3p9 imx581 imx709; do
            wget -qO /run/check "http://127.0.0.1:8080/$lens.raw"
            test "$(stat -c %s /run/check)" = 48
            test "$(sha256sum /run/check | cut -d ' ' -f1)" = "$(sha256sum "$dir/$lens.raw" | cut -d ' ' -f1)"
        done
        echo "PASS RAM HTTP loopback still x4"
    else
        echo "PASS RAM HTTP loopback"
    fi
    echo SALAMI_CAMERA_RAM_QEMU_PASS
    exit 0
fi

grep -Fxq oneplus,salami /run/compatible
grep -Fxq qcom,sm8550 /run/compatible
sensor=/sys/firmware/devicetree/base/soc@0/cci@ac15000/i2c-bus@0/camera@10
primary_power=/sys/bus/platform/devices/ac15000.cci/power
test -d "$sensor"
for disk in /dev/sd*; do
    [ ! -b "$disk" ] || blockdev --setro "$disk"
done
mount -t configfs configfs /sys/kernel/config
mount -t debugfs debugfs /sys/kernel/debug || :
(
    until /bin/usb-gadget && ifconfig usb0 192.168.77.2 netmask 255.255.255.0 up; do
        sleep 2
    done
    cat > /run/udhcpd.conf <<'END'
start 192.168.77.10
end 192.168.77.10
interface usb0
option subnet 255.255.255.0
option lease 600
lease_file /run/udhcpd.leases
pidfile /run/udhcpd.pid
END
    udhcpd /run/udhcpd.conf
    exec httpd -f -p 192.168.77.2:8080 -h "$dir"
) &

snapshot() {
    {
        dmesg | grep -Ei 'imx(890|581|709)|s5k3p9|phb110.aux|phb110.vcm|ak7377|dw9800s|phb110 perf|phb110 latency|camss|ac1[56]000.cci|acb7000.isp|csiphy|camcc|cam_v(af|ana|io|dig|_custom)|phb110.*csid' || :
        grep -Ei 'imx890|ac1[56]000|acb7000|camcc' /sys/kernel/debug/devices_deferred 2>/dev/null || :
        grep -Ei 'csid|csiphy|acb7000|ac1[56]000' /proc/interrupts || :
        echo "SMMU fault messages=$(dmesg | grep -Eic '(smmu|iommu).*([^[:alpha:]]fault([^[:alpha:]]|$)|translation error)')"
        echo "Kernel warnings=$(dmesg | grep -Ec 'WARNING: CPU:|cut here|BUG:|Oops:|Kernel panic')"
        dmesg | grep -Ei 'cam_cc_.*(stuck|failed)|clk_branch_wait|clk_core_enable' || :
    } > /run/snapshot
    mv /run/snapshot "$dir/drivers.txt"
}

split_camera_irqs() {
    echo "irq_affinity before:"
    while read -r num rest; do
        irq=${num%:}
        case "$rest" in
            *acb7000.isp_msm_csid[012]*)
                echo "irq=$irq csid old=$(cat /proc/irq/$irq/smp_affinity)"
                echo 2 > "/proc/irq/$irq/smp_affinity" || echo "irq=$irq csid set_failed"
                echo "irq=$irq csid new=$(cat /proc/irq/$irq/smp_affinity)"
                ;;
            *ac1[56]000.cci*)
                echo "irq=$irq cci old=$(cat /proc/irq/$irq/smp_affinity)"
                echo 4 > "/proc/irq/$irq/smp_affinity" || echo "irq=$irq cci set_failed"
                echo "irq=$irq cci new=$(cat /proc/irq/$irq/smp_affinity)"
                ;;
        esac
    done < /proc/interrupts
}

driver=imx890
model=imx890
address=10
program=capture
run_camera() {
    client=
    media=
    for i in $(seq 1 20); do
        for d in /sys/bus/i2c/devices/*-00"$address"; do
            [ "$(readlink -f "$d/of_node")" = "$sensor" ] || continue
            client=$d
        done
        # mc-devnode.c uses a bus, with mdev->dev as the parent.
        for m in /sys/bus/media/devices/media*; do
            [ -e "$m" ] || continue
            [ "$(readlink -f "$m/../of_node")" = /sys/firmware/devicetree/base/soc@0/isp@acb7000 ] || continue
            media=/dev/$(basename "$m")
        done
        if [ -n "$client" ] && [ -L "$client/driver" ] && [ -c "$media" ]; then break; fi
        sleep 1
    done
    echo "client=$client media=$media"
    for m in /sys/bus/media/devices/media*; do
        [ ! -e "$m" ] || echo "found $(readlink -f "$m")"
    done
    [ -n "$client" ] && [ "$(readlink -f "$client/driver")" = "/sys/bus/i2c/drivers/$driver" ] || return 2
    [ -c "$media" ] || return 3
    echo streaming > "$dir/status.txt"
    tmo=20
    if [ -e /cal-test ] || [ -e /still-test ]; then tmo=45; fi
    if [ -e /soak-test ]; then tmo=55; fi
    timeout "$tmo" "$program" "$media" "$model $(basename "$client")"
}

benchmark() {
    model=$1 bus=$2 port=$3 address=$4
    alloc=$5 PHB110_BENCH=$6
    export PHB110_BENCH
    sensor=/sys/firmware/devicetree/base/soc@0/cci@ac"$bus"000/i2c-bus@"$port"/camera@"$address"
    if [ "$model" = imx890 ]; then
        program=capture driver=imx890
    else
        program=capture-"$model" driver=phb110-aux
    fi
    flag=/sys/module/qcom_camss/parameters/salami_contig
    case "$alloc" in sg) value=N ;; dc) value=Y ;; *) return 6 ;; esac
    echo "$value" > "$flag" || return 6
    [ "$(cat "$flag")" = "$value" ] || return 6
    echo "profile=$model-$alloc-$PHB110_BENCH"
    result=0
    if [ -e /qos-test ]; then
        with_cci "/sys/bus/platform/devices/ac${bus}000.cci/power" run_camera || result=$?
    elif [ -e /latency-test ]; then
        with_cci "/sys/bus/platform/devices/ac${bus}000.cci/power" with_latency "$7" run_camera || result=$?
    else
        with_cci "/sys/bus/platform/devices/ac${bus}000.cci/power" run_camera || result=$?
    fi
    if [ -f /still-test ]; then
        if [ -f "$dir/$model.raw" ]; then
            sha256sum "$dir/$model.raw" > "/run/$model.digest" && mv "/run/$model.digest" "$dir/$model.txt" || result=8
        else
            result=9
        fi
    fi
    echo "result=$model rc=$result"
    sleep 2
    status=/sys/bus/platform/devices/ac${bus}000.cci/power/runtime_status
    for retry in 1 2 3 4 5; do
        [ "$(cat "$status")" = active ] || break
        sleep 1
    done
    echo "cci=$bus idle=$(cat "$status")"
    return "$result"
}

(
    while :; do snapshot; sleep 3; done
) &
snap=$!
{
    rc=0
    sleep 5
    load_camera || rc=4
    band=/sys/module/qcom_camss/parameters/salami_native_band
    refill=/sys/module/qcom_camss/parameters/salami_refill
    if [ "$rc" = 0 ] && [ -e /perf-test ]; then
        sleep 12
        export IMX890_SCENE_ONLY=1
        if [ -e /vcm-test ]; then
            export PHB110_REQUIRE_VCM=1
        fi
        if [ -e /qos-test ]; then
            echo "cpu0_sysfs_qos=$(cat "$qos")"
            echo "driver_qos=$(cat /sys/module/qcom_camss/parameters/salami_latency_us)"
        fi
        if [ -e /soak-test ]; then
            split_camera_irqs
            benchmark imx890 15 0 10 dc soak 0 || rc=1
            while read -r model bus port address; do
                benchmark "$model" "$bus" "$port" "$address" dc soak 0 || rc=1
            done < /aux-test
        elif [ -e /cal-test ]; then
            benchmark imx890 15 0 10 dc cal 0 || rc=1
            while read -r model bus port address; do
                benchmark "$model" "$bus" "$port" "$address" dc cal 0 || rc=1
            done < /aux-test
        elif [ -e /fast-test ]; then
            benchmark imx890 15 0 10 dc fast 1000 || rc=1
            while read -r model bus port address; do
                us=0
                if [ "$model" = imx709 ]; then us=1000; fi
                benchmark "$model" "$bus" "$port" "$address" dc fast "$us" || rc=1
            done < /aux-test
        elif [ -e /latency-test ]; then
            for us in 0 1000 100 0; do
                benchmark imx890 15 0 10 dc steady "$us" || rc=1
            done
            while read -r model bus port address; do
                if [ "$model" = imx709 ]; then
                    limits='0 1000 100 0'
                else
                    limits=0
                fi
                for us in $limits; do
                    benchmark "$model" "$bus" "$port" "$address" dc steady "$us" || rc=1
                done
            done < /aux-test
        else
            benchmark imx890 15 0 10 sg full || rc=1
            for method in full sparse steady; do
                benchmark imx890 15 0 10 dc "$method" || rc=1
            done
            while read -r model bus port address; do
                benchmark "$model" "$bus" "$port" "$address" dc steady || rc=1
            done < /aux-test
        fi
        client=
        unset IMX890_SCENE_ONLY PHB110_BENCH PHB110_REQUIRE_VCM
    elif [ "$rc" = 0 ] && [ -e /aux-test ]; then
        sleep 12
        driver=phb110-aux
        export IMX890_SCENE_ONLY=1
        for cycle in 1 2; do
            echo "aux_cycle=$cycle"
            while read -r model bus port address; do
                sensor=/sys/firmware/devicetree/base/soc@0/cci@ac"$bus"000/i2c-bus@"$port"/camera@"$address"
                program=capture-"$model"
                echo "profile=$model"
                result=0
                with_cci "/sys/bus/platform/devices/ac${bus}000.cci/power" run_camera || result=$?
                echo "result=$model rc=$result"
                [ "$result" = 0 ] || rc=1
                sleep 3
                status=/sys/bus/platform/devices/ac${bus}000.cci/power/runtime_status
                for retry in 1 2 3 4; do
                    [ "$(cat "$status")" != active ] || sleep 1
                done
                echo "cci=$bus idle=$(cat "$status")"
            done < /aux-test
            [ "$rc" = 0 ] || break
        done
        client=
        unset IMX890_SCENE_ONLY
    elif [ "$rc" = 0 ] && [ -e /stream-test ]; then
        sleep 12
        export IMX890_SCENE_ONLY=1
        for cycle in 1 2; do
            echo "profile=stream-$cycle"
            run_camera || { rc=$?; break; }
            sleep 4
        done
        unset IMX890_SCENE_ONLY
    elif [ "$rc" = 0 ] && [ -e "$refill" ]; then
        sleep 12
        echo 'profile=single-1500'
        export IMX890_SINGLE
        for IMX890_SINGLE in short long short-repeat gain16 restore; do
            run_camera || { rc=$?; break; }
            sleep 3
        done
        unset IMX890_SINGLE
        echo "single_rc=$rc"
        if [ "$rc" = 0 ]; then
            # On PHB110, pattern 2 can stop CSI output even though the
            # sensor's counter keeps advancing. Keep the scene test separate.
            export IMX890_SCENE_ONLY=1
            for mode in 1 2 3; do
                echo "$mode" > "$refill"
                echo "profile=refill-$mode"
                rc=0
                run_camera || rc=$?
                [ "$rc" = 1 ] || break
                sleep 3
            done
            if [ "$rc" = 1 ]; then
                echo 0 > "$refill"
                echo 'profile=lite-1500'
                export IMX890_COMPARE_LITE=1
                rc=0
                run_camera || rc=$?
                unset IMX890_COMPARE_LITE
            fi
            unset IMX890_SCENE_ONLY
        fi
    elif [ "$rc" = 0 ] && [ -e "$band" ]; then
        sleep 12
        echo 'profile=reference-1500'
        run_camera || rc=$?
        if [ "$rc" = 1 ]; then
            sleep 5
            echo 1 > "$band"
            echo 'profile=native-1200'
            rc=0
            export IMX890_LONG_START=1
            run_camera || rc=$?
            unset IMX890_LONG_START
        fi
        if [ "$rc" = 1 ]; then
            sleep 5
            echo 0 > "$band"
            echo 'profile=reference-1500-alternate'
            export IMX890_ALTERNATE=1
            rc=0
            run_camera || rc=$?
        fi
    elif [ "$rc" = 0 ]; then
        run_camera || rc=$?
    fi
    echo "capture_rc=$rc"
    sleep 3
    if [ -n "${client:-}" ]; then
        for retry in 1 2 3 4; do
            [ "$(cat "$client/power/runtime_status")" != active ] || sleep 1
        done
        echo "runtime_status=$(cat "$client/power/runtime_status")"
    fi
    kill "$snap" 2>/dev/null || :
    wait "$snap" 2>/dev/null || :
    snapshot
    cp "$dir/drivers.txt" "$dir/active.txt"
    unload_camera || rc=4
    snapshot
    echo "finished rc=$rc" > "$dir/status.txt"
} > "$dir/camera.txt" 2>&1
exit 0
