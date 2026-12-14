# Run separately so that waiting for a DRM modeset lock cannot stop the kernel relay.
(
    printf '<6>SALAMI_DISPLAY_PHASE observe-panel schedule=panel\n' >/dev/kmsg
    for n in $(seq 1 20); do
        read -r up rest </proc/uptime
        [ "${up%.*}" -lt 171 ] || break
        sample_panel
        sleep 7
    done
) &
