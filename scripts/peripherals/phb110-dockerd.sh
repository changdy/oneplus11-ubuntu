#!/bin/sh
# Opt in on this boot only. Preserve administrator configs and link6 rollback.
set -eu
full="4c3546952b7600e4aa5916a49f773c1f0d777fe22097da469f132b8b4bb78a44 72d1dc9a052787a73ab272818f5d4bd08ec84e8ea037f718a1080a969ce370d8"
split="1078b6d77b474e42af1656c9d1be6f5d9b841438dfb16d2800e66869a785765d d07497977b42e69bd62e5f65676c980362ae57c383eca7ced43e66f852e66734"
split_cam="e643efa2e832129140c8c22af421ee18a7ad247c90c591297c9c7dfb1ed794a9 f009cb92145944c0e94504254d60b63061ce48e76997f7b3618be3302b9a0670"
unified="631024ee5bddea5339e486e913930746f4f59e940fe7c94b800504aec686e8b0 e170fdf9edba165d0b6e6b84e09e6dafefb3ecefec72175b6e41c129bc04d01a"
unified_wdt="c0f99969383f061f295595a86a860ae0f7529598f1ee26d9e3db6655a94ce345 0074962a2ca3960dfd47b150fec2ce3b147915ed5c36eef202ed99f6af302397"
unified_psi="cbe633e69ab477ff296f0693a4d954ea4270016f90a2d8d030f0ff721ed2b436 c779928c07dd6b8f1224ae6134956cb315b56c3dec6be9c9c8d10587e74a3137"
unified_binder="5f41370390ecf5ed9984a5190b6b1454a9077831a895ff01d2619054ea726286 6de561207060468fb73a2339d2caf5518461d44e19bbba3112abe7e2e0cf97bc"
legacy=c560676a4430f82fb21f095c8f30a2ddcd8d7b7f96e42ce604c9770c7cdb6442
config=/etc/docker/daemon.json
defaults=/usr/local/lib/salami/docker-defaults.json

paired() {
    printf '%s\n' "$1" | cmp -s - /run/salami-usb-voice/active &&
        printf '%s\0' "$1" | cmp -s - /sys/firmware/devicetree/base/oneplus,salami-voice-pair &&
        printf '%s  %s\n' "${1%% *}" /sys/kernel/notes | sha256sum -c --status -
}

if [ -f /run/salami-full/module.sha256 ] && [ -f "$defaults" ] &&
    [ -f "$config" ] && [ ! -L "$config" ] &&
    printf '%s  %s\n' "$legacy" "$config" | sha256sum -c --status - &&
    { paired "$full" || paired "$split" || paired "$split_cam" || paired "$unified" || paired "$unified_wdt" || paired "$unified_psi" || paired "$unified_binder"; }; then
    exec /usr/bin/dockerd "$@" --config-file "$defaults"
fi
exec /usr/bin/dockerd "$@"
