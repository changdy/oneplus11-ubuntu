set -eu
test "$(cat /run/salami-userdata-trial/boot-id)" = rpmh-ram-20261208T114828Z
test "$(findmnt -nro FSTYPE /)" = overlay
printf 'greeter processes '; pgrep -cx phrog || :
printf '/dev/shm mount '; findmnt -nro FSTYPE /dev/shm || :
printf '/dev/shm containing mount '; findmnt -nr -T /dev/shm -o FSTYPE || :
printf 'staged RAM directories '; find /dev/shm -mindepth 1 -maxdepth 1 -type d -name 'salami-mm0-gui.*' | wc -l
test ! -r /run/salami-mm0-gui/greeter.png || stat -c 'greeter PNG %s bytes' /run/salami-mm0-gui/greeter.png
