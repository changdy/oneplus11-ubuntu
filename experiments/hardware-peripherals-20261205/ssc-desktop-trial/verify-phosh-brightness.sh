set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
read -r archive < "$here/../phosh-source-archive-path.txt"
[[ $archive == /tmp/salami-phosh-torch.*/phosh_0.54.0.orig.tar.xz ]]
work=$(mktemp -d /tmp/salami-phosh-brightness-qa.XXXXXXXX)
cd "$work"
sha256sum "$archive"
tar -xf "$archive" --wildcards '*/src/auto-brightness*.c' '*/src/auto-brightness*.h' \
    '*/src/backlight.h' '*/tests/test-auto-brightness-bucket.c'
apt-get download libglib2.0-dev:amd64=2.80.0-6ubuntu3.10
sha256sum libglib2.0-dev_*.deb
dpkg-deb -x libglib2.0-dev_*.deb dev
src=$work/phosh-0.54.0/src
touch phosh-config.h
cat > backlight-fixture.c <<'C'
#include "backlight.h"

GType phosh_backlight_get_type(void)
{
    return G_TYPE_OBJECT;
}
C
cat > flash-response.c <<'C'
#include <stdio.h>
#include "auto-brightness-bucket.h"

int main(void)
{
    static const double lux[] = {8.0, 240.0, 8.0};
    double levels[G_N_ELEMENTS(lux)];
    g_autoptr(PhoshAutoBrightnessBucket) bucket = phosh_auto_brightness_bucket_new();
    PhoshAutoBrightness *tracker = PHOSH_AUTO_BRIGHTNESS(bucket);

    for (size_t i = 0; i < G_N_ELEMENTS(lux); i++) {
        phosh_auto_brightness_add_ambient_level(tracker, lux[i]);
        levels[i] = phosh_auto_brightness_get_brightness(tracker);
        printf("Phosh brightness bucket at %.0f lux = %.2f\n", lux[i], levels[i]);
    }
    return !(levels[0] == levels[2] && levels[1] > levels[0]);
}
C
includes=(-I . -I "$src" -I dev/usr/include/glib-2.0 -I dev/usr/lib/x86_64-linux-gnu/glib-2.0/include)
common=("$src/auto-brightness.c" "$src/auto-brightness-bucket.c" backlight-fixture.c)
libs=(-l:libgobject-2.0.so.0 -l:libglib-2.0.so.0 -lm)
gcc "${includes[@]}" -include float.h "${common[@]}" phosh-0.54.0/tests/test-auto-brightness-bucket.c \
    "${libs[@]}" -o upstream-test
gcc "${includes[@]}" "${common[@]}" flash-response.c "${libs[@]}" -o flash-response
./upstream-test
./flash-response
