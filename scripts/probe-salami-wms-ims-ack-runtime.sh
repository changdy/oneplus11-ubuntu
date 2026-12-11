#!/usr/bin/env bash
# Run the candidate in ModemManager's mount namespace for one test window.
set -euo pipefail
umask 077

stage=/run/salami-wms-ims-ack
unit=ModemManager.service
stock=/usr/sbin/ModemManager
override=/run/systemd/system/$unit.d/99-salami-wms-ims-ack.conf
recovery=salami-wms-ims-ack-restore

fail() { printf '%s\n' "$1" >&2; exit 1; }
[[ $EUID == 0 && $(findmnt -nro FSTYPE --target /run) == tmpfs ]] ||
    fail 'The test requires root and a temporary /run.'
exec {lock}>/run/lock/salami-wms-ims-ack.lock
flock "$lock"

digest_of() { sha256sum -- "$1" | cut -d ' ' -f1; }

running_digest() {
    local pid
    pid=$(systemctl show -p MainPID --value "$unit") || return 1
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
    digest_of "/proc/$pid/exe"
}

active_gsm_profiles() {
    nmcli -t -f UUID,TYPE connection show --active | awk -F: '$2 == "gsm" { print $1 }'
}

restore_gsm_profile() {
    local profile=$1 deadline=$((SECONDS + 45)) active requested=no

    while (( SECONDS < deadline )); do
        active=$(active_gsm_profiles) || return 1
        if grep -Fxq -- "$profile" <<< "$active"; then
            return 0
        fi
        if [[ $requested == no ]] &&
            LC_ALL=C nmcli -t -f TYPE,STATE device status | grep -Eq '^gsm:(connected|disconnected)$'; then
            requested=yes
            nmcli --wait 20 connection up uuid "$profile" >/dev/null || :
        fi
        sleep 1
    done
    printf 'The original GSM profile did not return within the recovery window.\n' >&2
    return 1
}

clear_stage() {
    rm -f -- "$stage/runner" "$stage/ModemManager" "$stage/dropin" "$stage/stock-digest" "$stage/gsm-profiles" &&
        rmdir -- "$stage"
}

restore() {
    local stock_digest profile
    [[ -d $stage ]] || return 0
    if [[ -e $override || -L $override ]]; then
        [[ -L $override && $(readlink -- "$override") == "$stage/dropin" ]] || return 1
        rm -- "$override" || return 1
    fi

    if [[ -s $stage/stock-digest && -f $stage/gsm-profiles ]]; then
        systemctl daemon-reload || return 1
        stock_digest=$(<"$stage/stock-digest")
        [[ $(digest_of "$stock") == "$stock_digest" ]] || return 1
        if [[ $(running_digest 2>/dev/null || :) != "$stock_digest" ]]; then
            if systemctl is-failed --quiet "$unit"; then
                systemctl reset-failed "$unit" || return 1
            fi
            systemctl restart "$unit" || return 1
        fi
        [[ $(running_digest) == "$stock_digest" ]] || return 1
        printf 'Original ModemManager executable verified\n'

        if [[ -s $stage/gsm-profiles ]]; then
            while IFS= read -r profile; do
                restore_gsm_profile "$profile" || return 1
            done < "$stage/gsm-profiles"
            printf 'Original GSM profiles are active\n'
        fi
    fi

    if systemctl is-active --quiet "$recovery.timer"; then
        systemctl stop "$recovery.timer" || return 1
    fi
    clear_stage
}

case ${1:-} in
    stop) [[ $# == 1 ]] || exit 2; restore; exit ;;
    start) [[ $# -ge 3 && $# -le 5 ]] || exit 2 ;;
    *) fail "Usage: sudo bash $0 start CANDIDATE SHA256 [SECONDS [inspect|set-primary]] | stop" ;;
esac

candidate=$2
expected_digest=$3
seconds=${4:-180}
mode=${5:-}
case $mode in ''|inspect|set-primary) ;; *) fail 'Invalid WMS primary trial mode.' ;; esac
[[ $expected_digest =~ ^[0-9a-f]{64}$ && $seconds =~ ^[1-9][0-9]*$ ]] || fail 'Invalid digest or duration.'
[[ ! -e $override && ! -L $override && ! -e $stage ]] || fail 'A WMS ACK trial already has runtime state.'
[[ $(dpkg-query -W -f='${Version}' modemmanager) == 1.25.95-1ubuntu1 ]] || fail 'The installed ModemManager version differs from the candidate base.'
[[ $(digest_of "$candidate") == "$expected_digest" ]] || fail 'Candidate SHA-256 mismatch.'
systemctl is-active --quiet "$unit" || fail 'ModemManager is not active.'
stock_digest=$(digest_of "$stock")
[[ $(running_digest) == "$stock_digest" ]] || fail 'The running daemon differs from the installed binary.'
profiles=$(active_gsm_profiles)

mkdir -m 700 -- "$stage"
cleanup_failed_start() {
    local result=$?
    trap - EXIT
    if ((result != 0)) && ! restore; then
        printf 'Immediate restoration did not finish; runtime recovery state was retained\n' >&2
    fi
    exit "$result"
}
trap cleanup_failed_start EXIT
trap 'exit 1' HUP INT TERM

install -m 700 -- "$0" "$stage/runner"
install -m 700 -- "$candidate" "$stage/ModemManager"
[[ $(digest_of "$stage/ModemManager") == "$expected_digest" ]] || fail 'Staged candidate SHA-256 mismatch.'
printf '\n%s\n' "$profiles" | sed '/^$/d' > "$stage/gsm-profiles"
printf '%s\n' "$stock_digest" > "$stage/stock-digest"
printf '[Service]\nBindReadOnlyPaths=%s/ModemManager:%s\n' "$stage" "$stock" > "$stage/dropin"
if [[ -n $mode ]]; then
    printf 'Environment=MM_SALAMI_SMS_WMS_TRIAL=%s\n' "$mode" >> "$stage/dropin"
fi
systemd-run --quiet --collect --unit="$recovery" --on-active="${seconds}s" \
    --timer-property=AccuracySec=1s --property=Type=oneshot --property=TimeoutStartSec=105s \
    /bin/bash "$stage/runner" stop
systemctl is-active --quiet "$recovery.timer"
install -d -- "$(dirname "$override")"
ln -s -- "$stage/dropin" "$override"
systemctl daemon-reload
systemctl restart "$unit"
[[ $(running_digest) == "$expected_digest" ]] || fail 'The service did not start the verified candidate.'
printf 'ModemManager candidate active for up to %s seconds\n' "$seconds"
