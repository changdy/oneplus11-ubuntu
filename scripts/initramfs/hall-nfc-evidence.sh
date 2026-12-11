#!/bin/sh
# Report independent Hall and NFC results from the temporary Salami RAM boot.
set -eu
umask 077

evidence=/run/evidence
report=$evidence/hall-nfc.txt

note() {
    read -r uptime _ < /proc/uptime
    printf '[%s] %s\n' "$uptime" "$1" >> "$report"
    printf 'salami: %s\n' "$1" > /dev/kmsg
}

: > "$report"
if ! grep -Fxq oneplus,salami "$evidence/compatible.txt"; then
    note 'Hall and NFC capture skipped on non-Salami hardware'
    exit 0
fi

note 'Hall capture starts in 10 seconds'
sleep 10
note 'Hall capture active. Move the slider through all three positions.'
if /bin/salami-hall-slider-evidence; then
    if grep -Fxq 'Hall observed position mask=0x7' "$evidence/hall-slider.txt"; then
        note 'Hall all positions observed'
    else
        note 'Hall capture ended before all three positions were observed'
    fi
else
    note 'Hall capture failed. See hall-slider.txt.'
fi

note 'NFC polling starts in 6 seconds'
sleep 6
note 'NFC polling starting. Hold an NDEF tag near the back of the phone.'
if /bin/salami-nfc-evidence; then
    if grep -Fxq 'NFC NDEF record decoded' "$evidence/nfc.txt"; then
        note 'NFC read an NDEF record and released the controller'
    else
        note 'NFC capture completed without a decoded record'
    fi
else
    note 'NFC capture failed. See nfc.txt.'
fi
