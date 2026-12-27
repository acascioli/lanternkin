#!/bin/sh
# Draws in the terminal the code that registers the first phone, to be scanned with the app.
# Run from your computer: first-code.sh <ssh target> <host name>
# The code works once and for one hour. It is a key to the server: clear the terminal afterwards.
set -eu
[ $# -eq 2 ] || { echo "usage: first-code.sh <ssh target> <host name>" >&2; exit 2; }
target=$1
host=$2
case $host in *[!a-z0-9.-]*|'') echo "invalid host name" >&2; exit 2 ;; esac

# shellcheck disable=SC2029 # The host name has only letters, digits, points and dashes.
ssh "$target" "host=$host sh -s" <<'REMOTE'
set -eu
command -v qrencode >/dev/null || { echo "qrencode is missing on the machine: apt install -y qrencode" >&2; exit 1; }
invite=$(runuser -u porchlight -- env DATABASE=/var/lib/porchlight/server.db /opt/porchlight/server invite | head -n 1)
[ "${#invite}" -eq 64 ] || { echo "the server did not give a code" >&2; exit 1; }
printf 'porchlight:first?v=1&s=https%%3A%%2F%%2F%s&i=%s' "$host" "$invite" | qrencode -l M -t ANSIUTF8
echo "Scan it with the first phone. It works once, for one hour."
REMOTE
