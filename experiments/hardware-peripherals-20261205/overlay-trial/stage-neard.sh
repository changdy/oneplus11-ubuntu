#!/bin/bash
set -euo pipefail

fixture=$1
scratch=$2
ubuntu=/opt/salami-build/phosh-peripherals-20261205T155157Z/work/rootfs
package=/tmp/salami-nfc-tools.sEASGEKG/neard_0.20-3_arm64.deb
printf '01b53d637ec554cc2af810d82dd77327785e06eae00c135e698299dc678788e3  %s\n' "$package" | sha256sum -c -
dpkg-deb -x "$package" "$scratch/neard-package"
install -d "$fixture/lib"
install -m 755 "$ubuntu/lib/ld-linux-aarch64.so.1" "$fixture/ld.so"
install -m 644 "$scratch/neard-package/usr/share/dbus-1/system.d/org.neard.conf" "$fixture/"
for program in "$scratch/neard-package/usr/libexec/nfc/neard" "$ubuntu/usr/bin/dbus-daemon" "$ubuntu/usr/bin/gdbus"; do
    install -m 755 "$program" "$fixture/"
    libs=$(qemu-aarch64-static -L "$ubuntu" -E LD_TRACE_LOADED_OBJECTS=1 "$program")
    if grep -Fq 'not found' <<< "$libs"; then
        printf '%s\n' "$libs" >&2
        exit 1
    fi
    while read -r library path; do
        install -m 644 "$ubuntu$path" "$fixture/lib/$library"
    done < <(awk '$2 == "=>" && $3 ~ /^\// { print $1, $3 }' <<< "$libs")
done

cat > "$fixture/neard-bus.conf" <<'CONF'
<busconfig>
  <type>system</type>
  <listen>unix:path=/run/dbus/system_bus_socket</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="org.freedesktop.DBus"/>
    <allow send_requested_reply="true"/>
    <allow receive_sender="*"/>
  </policy>
  <include>org.neard.conf</include>
</busconfig>
CONF
