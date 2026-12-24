#!/bin/sh
# Run as root in the booted guest. Never replace an existing profile.
set -eu
export LC_ALL=C
grep -qw apparmor /sys/kernel/security/lsm
aa-enabled
name=salami-check-$$
policy="profile $name {
  /usr/bin/dash rix,
  /usr/lib/** mr,
  /etc/ld.so.cache r,
  /etc/hostname r,
  audit deny /etc/passwd r,
}"
load_policy() {
    printf '%s\n' "$policy" | apparmor_parser -K "$1"
}
read_file='IFS= read -r line < "$1"'
dash -c "$read_file" check /etc/passwd
load_policy -a
trap 'load_policy -R' EXIT
grep -Fxq "$name (enforce)" /sys/kernel/security/apparmor/profiles
aa-exec -p "$name" -- /usr/bin/dash -c "$read_file" check /etc/hostname
if error=$(aa-exec -p "$name" -- /usr/bin/dash -c "$read_file" check /etc/passwd 2>&1); then
    echo "AppArmor allowed the forbidden read" >&2
    exit 1
fi
case "$error" in
    *'/etc/passwd: Permission denied'*) ;;
    *) echo "$error" >&2; exit 1 ;;
esac
load_policy -R
trap - EXIT
echo "Salami AppArmor enforcement passed"
