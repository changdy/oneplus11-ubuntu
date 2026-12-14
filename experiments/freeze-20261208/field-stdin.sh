# One complete payload line precedes the private sudo input on the SSH channel.
IFS= read -r payload || exit 1
case "$payload" in ''|*[!A-Za-z0-9+/=]*) exit 1 ;; esac
printf %s "$payload" | base64 -d >/dev/null 2>&1 || exit 1
exec sudo -S -p '' /bin/sh -c 'printf %s "$1" | base64 -d | /bin/sh' salami-field "$payload"
