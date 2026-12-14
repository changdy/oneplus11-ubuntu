# Temporary module views for PHB110. Keep both original files on userdata.
trial_stage=/run/salami-boot-modules
trial_dir=/newroot/usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers
trial_msm=$trial_dir/gpu/drm/msm/msm.ko
trial_iris=$trial_dir/media/platform/qcom/iris/qcom-iris.ko
trial_check() {
    [ -f "$1" ] && [ ! -L "$1" ] && [ "$(readlink -f "$1")" = "$1" ] &&
        trial_sha=$(sha256sum "$1") && [ "${trial_sha%% *}" = "$2" ]
}
trial_originals() {
    trial_check "$trial_msm" 2042adce8b33e9831b08307df9dec287179497aa7a54f575d6bf374c5ec41eda &&
        trial_check "$trial_iris" 74696e0d25f17466517da183bd96b29c14a9ce78480843b8b7d4462647693116
}
trial_replacements() {
    trial_check "$1" b884aed856e19f255cf84676617abeac930af405a46fbefabe538ec09e05b513 &&
        trial_check "$2" 1a3ad23d3f0d7970b74ac41515b7bc014b1dfa8614d7b407c6546a3b582fc7f9
}
trial_mounted_msm=0
trial_mounted_iris=0
trial_pair() {
    [ ! -e /sys/module/msm ] && [ ! -e /sys/module/qcom_iris ] || return 1
    grep -q ' /run tmpfs ' /proc/mounts || return 1
    mkdir -m 0755 "$trial_stage" || return 1
    cp /etc/boot-msm.ko "$trial_stage/msm.ko" || return 1
    cp /etc/boot-qcom-iris.ko "$trial_stage/qcom-iris.ko" || return 1
    chmod 0644 "$trial_stage/msm.ko" || return 1
    chmod 0600 "$trial_stage/qcom-iris.ko" || return 1
    trial_replacements "$trial_stage/msm.ko" "$trial_stage/qcom-iris.ko" || return 1
    mount -o bind "$trial_stage/msm.ko" "$trial_msm" || return 1
    trial_mounted_msm=1
    mount -o bind,remount,ro "$trial_stage/msm.ko" "$trial_msm" || return 1
    mount -o bind "$trial_stage/qcom-iris.ko" "$trial_iris" || return 1
    trial_mounted_iris=1
    mount -o bind,remount,ro "$trial_stage/qcom-iris.ko" "$trial_iris" || return 1
    trial_replacements "$trial_msm" "$trial_iris" || return 1
    grep -Fq " $trial_msm tmpfs ro," /proc/mounts && grep -Fq " $trial_iris tmpfs ro," /proc/mounts
}
if ! trial_originals; then
    report "MM pair skipped, unmatched root modules"
elif trial_pair; then
    report "MM pair active, read-only module views from tmpfs"
else
    if [ "$trial_mounted_iris" = 1 ]; then umount "$trial_iris" || diagnostics "REJECT partial Iris view"; fi
    if [ "$trial_mounted_msm" = 1 ]; then umount "$trial_msm" || diagnostics "REJECT partial MDSS view"; fi
    trial_originals || diagnostics "REJECT unexpected module pair"
    report "MM pair skipped, original views restored"
fi
