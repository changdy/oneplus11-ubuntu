#!/usr/bin/env bash
# Persistent host lifecycle manager for PHB110 Hexagon v73 CDSP + glibc FastRPC Root PD.
# Keeps host /sys/devices/soc0/soc_id (519), machine (SM8550), and /usr/lib completely untouched.
set -euo pipefail
umask 022

RUNTIME_ROOT=/usr/lib/salami-npu
RUN_DIR=/run/salami-npu
LOCK_FILE=/run/lock/salami-cdsp-runtime.lock
FW_PARAM=/sys/module/firmware_class/parameters/path
MANIFEST_SHA='11c24f83d6fe2d991f5481ec53c041cd292a66df921eaf4cec9f85b9b96ae672'
SHELL_SIGNED_SHA='078bb4777097634af6a122b60e0d439912e3f3e75237a1595e13d566643b5e2d'
SHELL_UNSIGNED_SHA='c56a6c067b4a42d11cf41feea4230fb2d8fb553e29ad189ae6883600282956cb'

log() { printf '[salami-cdsp-npu] %s\n' "$*"; }
fail() { printf '[salami-cdsp-npu] ERROR: %s\n' "$*" >&2; exit 1; }

find_cdsp() {
    local d found=()
    for d in /sys/class/remoteproc/remoteproc*; do
        if [[ -r $d/name && $(<"$d/name") == cdsp ]]; then
            found+=("$d")
        fi
    done
    [[ ${#found[@]} == 1 ]] || fail "Expected exactly one CDSP remoteproc, got ${#found[@]}"
    printf '%s\n' "${found[0]}"
}

fw_path_is() {
    [[ $(cat "$FW_PARAM" && printf '.') == "$1"$'\n.' ]]
}

stop_rpcd() {
    local pid
    if [[ -f $RUN_DIR/cdsprpcd.pid ]]; then
        pid=$(cat "$RUN_DIR/cdsprpcd.pid" 2>/dev/null || true)
        if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null || true
            for _ in 1 2 3 4 5; do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.5
            done
            kill -KILL "$pid" 2>/dev/null || true
        fi
        rm -f "$RUN_DIR/cdsprpcd.pid"
    fi
}

do_stop() {
    local dev
    dev=$(find_cdsp)
    exec {lock}>"$LOCK_FILE"
    flock -w 10 "$lock" || log "Warning: lock wait timed out, proceeding with stop"

    stop_rpcd

    if [[ $(<"$dev/state") != offline ]]; then
        log "Stopping CDSP..."
        printf 'stop\n' > "$dev/state" || true
        for _ in 1 2 3 4 5; do
            [[ $(<"$dev/state") == offline ]] && break
            sleep 0.5
        done
    fi

    local cur_fw
    cur_fw=$(cat "$FW_PARAM")
    if [[ $cur_fw == "$RUN_DIR/cdsp-firmware" ]]; then
        printf '\000' > "$FW_PARAM"
    fi

    for _ in 1 2 3 4; do
        if [[ ! -e /dev/fastrpc-cdsp && ! -e /dev/fastrpc-cdsp-secure ]]; then
            break
        fi
        sleep 0.5
    done

    rm -rf --one-file-system -- "$RUN_DIR"
    log "Stopped (cdsp=$(<"$dev/state"), fastrpc=$(test -e /dev/fastrpc-cdsp && echo present || echo absent))"
}

do_start() {
    [[ $EUID == 0 ]] || fail "Must run as root"
    tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
        fail "Live device tree does not match oneplus,salami"
    [[ -d $RUNTIME_ROOT/cdsp-firmware && -x $RUNTIME_ROOT/fastrpc-rootpd/cdsprpcd && -d $RUNTIME_ROOT/deps ]] ||
        fail "Runtime files missing under $RUNTIME_ROOT"

    local dev
    dev=$(find_cdsp)
    [[ $(<"$dev/firmware") == qcom/sm8550/oneplus/salami/cdsp.mdt ]] ||
        fail "Unexpected CDSP firmware name: $(<"$dev/firmware")"

    exec {lock}>"$LOCK_FILE"
    flock -w 10 "$lock" || log "Warning: lock wait timed out, proceeding with stop"

    # Idempotent restart if already cleanly running
    if [[ $(<"$dev/state") == running && -c /dev/fastrpc-cdsp && -f $RUN_DIR/cdsprpcd.pid ]]; then
        local pid
        pid=$(cat "$RUN_DIR/cdsprpcd.pid" 2>/dev/null || true)
        if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
            log "Already running (pid=$pid)"
            exit 0
        fi
    fi

    # Ensure DMA heap and overlay support are loaded
    if [[ ! -c /dev/dma_heap/system ]]; then
        modprobe system_heap
        for _ in 1 2 3 4 5; do [[ -c /dev/dma_heap/system ]] && break; sleep 0.2; done
        [[ -c /dev/dma_heap/system ]] || fail "/dev/dma_heap/system not available"
    fi
    grep -qw overlay /proc/filesystems || modprobe overlay

    # Clean up any stale run dir before staging
    stop_rpcd
    rm -rf --one-file-system -- "$RUN_DIR"
    mkdir -p "$RUN_DIR"/{cdsp-firmware,dsp-skel,usr-lib-overlay/rfsa/adsp,usr-lib-overlay/dsp}
    chmod 755 "$RUN_DIR"

    # 1. Stage and verify COS15 831 CDSP firmware
    local fw_src="$RUNTIME_ROOT/cdsp-firmware"
    [[ $(sha256sum < "$fw_src/CDSP-SHA256SUMS") == "$MANIFEST_SHA  -" ]] ||
        fail "CDSP firmware manifest SHA-256 mismatch"
    install -m 644 "$fw_src/CDSP-SHA256SUMS" "$RUN_DIR/cdsp-firmware/CDSP-SHA256SUMS"
    while read -r _ rel; do
        install -D -m 644 "$fw_src/$rel" "$RUN_DIR/cdsp-firmware/$rel"
    done < "$RUN_DIR/cdsp-firmware/CDSP-SHA256SUMS"
    (cd "$RUN_DIR/cdsp-firmware" && sha256sum -c --strict --quiet CDSP-SHA256SUMS)

    # 2. Extract and verify stock CDSP shells & C++ libs read-only from dsp_a
    local dsp_dev=/dev/disk/by-partlabel/dsp_a
    [[ -b $dsp_dev ]] || fail "Missing $dsp_dev"
    local name
    for name in fastrpc_shell_3 fastrpc_shell_unsigned_3 libc++.so.1 libc++abi.so.1; do
        debugfs -R "dump /cdsp/$name $RUN_DIR/dsp-skel/$name" "$dsp_dev" >/dev/null 2>&1 ||
            fail "Failed to read /cdsp/$name from $dsp_dev"
    done
    [[ $(sha256sum < "$RUN_DIR/dsp-skel/fastrpc_shell_3") == "$SHELL_SIGNED_SHA  -" ]] ||
        fail "fastrpc_shell_3 SHA-256 mismatch"
    [[ $(sha256sum < "$RUN_DIR/dsp-skel/fastrpc_shell_unsigned_3") == "$SHELL_UNSIGNED_SHA  -" ]] ||
        fail "fastrpc_shell_unsigned_3 SHA-256 mismatch"

    # Copy matching QNN v73 skeleton & catalog into DSP search path
    cp -a "$RUNTIME_ROOT/hexagon/"* "$RUN_DIR/dsp-skel/"
    cp -a "$RUN_DIR/dsp-skel/"* "$RUN_DIR/usr-lib-overlay/rfsa/adsp/"
    cp -a "$RUN_DIR/dsp-skel/"* "$RUN_DIR/usr-lib-overlay/dsp/"
    chmod -R a+rX "$RUN_DIR/dsp-skel" "$RUN_DIR/usr-lib-overlay"

    # Private identity mapping files (ONLY bind-mounted into cdsprpcd namespace and NPU container)
    printf '603\n' > "$RUN_DIR/fake_soc_id"
    printf 'QCS8550\n' > "$RUN_DIR/fake_machine"
    chmod 644 "$RUN_DIR/fake_soc_id" "$RUN_DIR/fake_machine"

    # 3. Boot CDSP remoteproc if offline
    if [[ $(<"$dev/state") == offline ]]; then
        fw_path_is '' || fail "firmware_class path override already in use: $(cat "$FW_PARAM")"
        printf '%s' "$RUN_DIR/cdsp-firmware" > "$FW_PARAM"
        fw_path_is "$RUN_DIR/cdsp-firmware" || fail "Kernel rejected CDSP firmware path"
        printf 'start\n' > "$dev/state"
        # Wait for /dev/fastrpc-cdsp to appear
        for _ in $(seq 1 40); do
            [[ $(<"$dev/state") == running ]] || fail "CDSP left running state: $(<"$dev/state")"
            [[ -c /dev/fastrpc-cdsp ]] && break
            sleep 0.25
        done
        # Clear override promptly once remoteproc finished loading firmware
        if fw_path_is "$RUN_DIR/cdsp-firmware"; then
            printf '\000' > "$FW_PARAM"
        fi
    fi
    [[ $(<"$dev/state") == running && -c /dev/fastrpc-cdsp ]] ||
        fail "CDSP did not expose /dev/fastrpc-cdsp"

    # 4. Launch glibc Root PD listener in a private mount namespace
    cat > "$RUN_DIR/run-cdsprpcd.sh" <<'NS_EOF'
#!/usr/bin/env bash
set -euo pipefail
run_dir=$1
rt_root=$2
mount --bind "$run_dir/fake_soc_id" /sys/devices/soc0/soc_id
mount --bind "$run_dir/fake_machine" /sys/devices/soc0/machine
mount -t overlay overlay -o "lowerdir=$run_dir/usr-lib-overlay:/usr/lib" /usr/lib
exec env HOME="$run_dir" TMPDIR="$run_dir" \
    LD_LIBRARY_PATH="$rt_root/fastrpc-rootpd:$rt_root/deps" \
    DSP_LIBRARY_PATH="/usr/lib/rfsa/adsp;/usr/lib/dsp" \
    ADSP_LIBRARY_PATH="/usr/lib/rfsa/adsp;/usr/lib/dsp" \
    "$rt_root/fastrpc-rootpd/cdsprpcd" rootpd cdsp
NS_EOF
    chmod 755 "$RUN_DIR/run-cdsprpcd.sh"
    setsid unshare --mount --propagation private "$RUN_DIR/run-cdsprpcd.sh" "$RUN_DIR" "$RUNTIME_ROOT" \
        </dev/null >"$RUN_DIR/cdsprpcd.log" 2>&1 {lock}>&- &
    local rpcd_pid=$!
    echo "$rpcd_pid" > "$RUN_DIR/cdsprpcd.pid"
    sleep 1
    kill -0 "$rpcd_pid" 2>/dev/null || fail "cdsprpcd exited early; see $RUN_DIR/cdsprpcd.log"

    log "Started cleanly (cdsp=running, fastrpc=/dev/fastrpc-cdsp, cdsprpcd_pid=$rpcd_pid, host_soc_id=$(cat /sys/devices/soc0/soc_id))"
}

do_status() {
    local dev pid=none alive=no
    dev=$(find_cdsp)
    if [[ -f $RUN_DIR/cdsprpcd.pid ]]; then
        pid=$(cat "$RUN_DIR/cdsprpcd.pid" 2>/dev/null || echo none)
        if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
            alive=yes
        fi
    fi
    printf 'cdsp_state=%s\n' "$(<"$dev/state")"
    printf 'fastrpc_cdsp=%s\n' "$(test -c /dev/fastrpc-cdsp && echo present || echo absent)"
    printf 'dma_heap_system=%s\n' "$(test -c /dev/dma_heap/system && echo present || echo absent)"
    printf 'cdsprpcd_pid=%s alive=%s\n' "$pid" "$alive"
    printf 'host_soc_id=%s\n' "$(cat /sys/devices/soc0/soc_id)"
    printf 'host_machine=%s\n' "$(cat /sys/devices/soc0/machine)"
    printf 'host_usr_lib_rfsa=%s\n' "$(test -e /usr/lib/rfsa && echo PRESENT || echo absent)"
    [[ $(<"$dev/state") == running && -c /dev/fastrpc-cdsp && $alive == yes ]]
}

case "${1:-}" in
    start) do_start ;;
    stop) do_stop ;;
    restart) do_stop; do_start ;;
    status) do_status ;;
    *) echo "Usage: $0 {start|stop|restart|status}" >&2; exit 2 ;;
esac
