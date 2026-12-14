# Called on the installed system and from the protected RAM observer.
sample_panel() {
    read -r now rest </proc/uptime
    printf 'PANEL_SAMPLE up=%s\n' "$now"
    for f in /sys/class/drm/card*-DSI-*/status /sys/class/drm/card*-DSI-*/enabled \
             /sys/class/drm/card*-DSI-*/dpms /sys/class/backlight/*/bl_power \
             /sys/class/backlight/*/actual_brightness; do
        [ -r "$f" ] || continue
        printf '%s ' "$f"; cat "$f" || :
    done
    for f in /sys/kernel/debug/dri/*/state; do
        [ -r "$f" ] || continue
        # debugfs can expose the same device under its minor and its device name.
        case "${f%/state}" in */[0-9]*) ;; *) continue ;; esac
        printf 'DRM_STATE %s\n' "$f"
        timeout -k 1 2 cat "$f" | awk '/^crtc\[|^connector\[|^plane\[|^[[:space:]]*(crtc|fb|enable|active|mode)=/ || /mode: "/' || :
    done
    awk 'tolower($0) ~ /s3908|synaptics|syna_tcm|rmi4|dpu|msm_dsi|mdss/ {
        n=0; for (i=2; $i ~ /^[0-9]+$/; i++) n+=$i; print "PANEL_IRQ", $NF, n
    }' /proc/interrupts
    timeout -k 1 3 python3 - <<'PY' || :
import ctypes as c, os, pathlib, re, time
lib = c.CDLL('libdrm.so.2', use_errno=True)
seq = lib.drmCrtcGetSequence
seq.argtypes = [c.c_int, c.c_uint32, c.POINTER(c.c_uint64), c.POINTER(c.c_uint64)]
for con in pathlib.Path('/sys/class/drm').glob('card*-DSI-*'):
    card = con.name.split('-')[0]
    if (con/'enabled').read_text().strip() != 'enabled':
        continue
    state = pathlib.Path('/sys/kernel/debug/dri') / card[4:] / 'state'
    if not state.exists():
        continue
    for crtc, block in re.findall(r'^crtc\[(\d+)\]:[^\n]*\n((?:^[ \t].*\n)+)', state.read_text(), re.M):
        if not re.search(r'^\s*active=1$', block, re.M):
            continue
        with open('/dev/dri/' + card, 'rb', buffering=0) as handle:
            counts = []
            for i in range(2):
                value, stamp = c.c_uint64(), c.c_uint64()
                rc = seq(handle.fileno(), int(crtc), c.byref(value), c.byref(stamp))
                counts.append(str(value.value) if not rc else f'error={rc}')
                if i == 0:
                    time.sleep(0.15)
            print('PANEL_VBLANK', card, crtc, *counts, flush=True)
PY
    ps -e -o comm=,stat=,wchan= | awk '$1 ~ /^(phoc|phrog|phosh|greetd)$/'
}
