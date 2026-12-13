#!/bin/sh
# Static mirror of the verified Iris QUERYCAP projection used by udev 259.
set -eu
PATH=/usr/bin:/bin
export PATH
LC_ALL=C
export LC_ALL

[ "$#" -eq 2 ] || exit 1
case "$1:$2" in
    qcom-iris-decoder:0) product='Iris Decoder' ;;
    qcom-iris-encoder:1) product='Iris Encoder' ;;
    *) exit 1 ;;
esac

IFS= read -r boot_id < /proc/sys/kernel/random/boot_id
IFS= read -r armed_id < /run/salami-iris-udev/boot-id
[ -n "$boot_id" ] && [ "$armed_id" = "$boot_id" ] || exit 1

IFS= read -r release < /proc/sys/kernel/osrelease
[ "$release" = '7.3.5-salami-phosh-adsp-rpmh-trial' ] || exit 1

dt=/sys/firmware/devicetree/base
printf 'oneplus,salami\000qcom,sm8550\000' | cmp -s - "$dt/compatible" || exit 1
printf 'OnePlus 11 (salami)\000' | cmp -s - "$dt/model" || exit 1
printf 'oplusboot.prjname=22811\000' | cmp -s - "$dt/chosen/fdt-handoff/stock-bootargs" || exit 1

module=/sys/module/qcom_iris
parent=/sys/devices/platform/soc@0/aa00000.video-codec
[ "$(readlink -f "$parent/driver/module")" = "$module" ] || exit 1
note=$(od -An -v -tx1 "$module/notes/.note.gnu.build-id" | tr -d ' \n')
[ "$note" = 040000001400000003000000474e5500__IRIS_BUILD_ID__ ] || exit 1

check_sha256()
{
    digest=$(sha256sum -- "$2") || return 1
    [ "${digest%% *}" = "$1" ]
}

check_sha256 d5a6c72c7c3a50e251f74c15672a47f63674aa12eda64086a7daffa49c4c55f8 \
    /usr/lib/udev/rules.d/60-persistent-v4l.rules || exit 1
check_sha256 40796ee432632840b77c592c64f1c2fc9d4f961bc4072b95056b405edebc60bf \
    /usr/lib/udev/v4l_id || exit 1

printf 'ID_V4L_VERSION=2\nID_V4L_PRODUCT=%s\nID_V4L_CAPABILITIES=:\n' "$product"
