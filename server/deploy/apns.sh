#!/bin/sh
# Lets an installed server reach iPhones through Apple, with a key of the developer account.
# Run from the Mac: apns.sh <ssh target> <key file .p8> <key id> <team id> [<app id>]
# To go back: apns.sh <ssh target> remove
# When the server does not start with the key, everything is put back as it was.
set -eu
usage() { echo "usage: apns.sh <ssh target> <key file .p8> <key id> <team id> [<app id>] | <ssh target> remove" >&2; exit 2; }
[ $# -ge 2 ] || usage
target=$1

if [ "$2" = remove ]; then
	[ $# -eq 2 ] || usage
	ssh "$target" 'rm -f /etc/systemd/system/porchlight.service.d/apns.conf /etc/porchlight/apns.p8 && systemctl daemon-reload && systemctl restart porchlight.service'
	echo "removed: revoke the key in the developer account too, if nothing else uses it"
	exit 0
fi

[ $# -ge 4 ] && [ $# -le 5 ] || usage
key=$2 id=$3 team=$4 app=${5:-app.porchlightmap.mobile}
case $id$team in *[!A-Z0-9]*) echo "invalid key id or team id" >&2; exit 2 ;; esac
[ ${#id} -eq 10 ] && [ ${#team} -eq 10 ] || { echo "key id and team id have 10 characters" >&2; exit 2; }
case $app in *[!A-Za-z0-9.-]*|'') echo "invalid app id" >&2; exit 2 ;; esac
grep -q 'BEGIN PRIVATE KEY' "$key" || { echo "$key is not a .p8 key" >&2; exit 2; }

build=$(mktemp -d)
staging=
# Also when the copy stops halfway: the key must not stay behind on the server.
trap 'rm -r "$build"; [ -z "$staging" ] || ssh "$target" "rm -rf $staging"' EXIT
trap 'exit 1' INT TERM
here=$(cd "$(dirname "$0")" && pwd)
sed -e "s/=KEY_ID/=$id/" -e "s/=TEAM_ID/=$team/" -e "s/=APP_ID/=$app/" "$here/apns.conf" > "$build/apns.conf"

staging=$(ssh "$target" 'mktemp -d')
scp -q "$build/apns.conf" "$target:$staging/apns.conf"
scp -q "$key" "$target:$staging/apns.p8"
ssh "$target" "staging=$staging sh -s" <<'REMOTE'
set -eu
place=/etc/systemd/system/porchlight.service.d
[ -e /etc/systemd/system/porchlight.service ] || { echo "install the server first" >&2; exit 1; }
# The service can reach only this machine and Apple: with a resolver elsewhere it would never find Apple.
grep -Eq '^nameserver[[:space:]]+(127\.|::1)' /etc/resolv.conf || {
	echo "names are resolved outside this machine: run \"apt install systemd-resolved\" on it, then try again" >&2
	exit 1
}
for file in "$place/apns.conf" /etc/porchlight/apns.p8; do
	[ ! -e "$file" ] || cp -p "$file" "$staging/$(basename "$file").old"
done
install -d -m 755 "$place"
install -d -m 700 /etc/porchlight
install -m 600 "$staging/apns.p8" /etc/porchlight/apns.p8
install -m 644 "$staging/apns.conf" "$place/apns.conf"

# Without a token the server must answer 401.
answers() {
	systemctl daemon-reload
	systemctl restart porchlight.service || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		sleep 1
		[ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8788/v1/shares)" != 401 ] || return 0
	done
	return 1
}
if ! answers; then
	echo "the server does not start with this key:" >&2
	journalctl -u porchlight.service -n 20 --no-pager -o cat >&2
	rm -f "$place/apns.conf" /etc/porchlight/apns.p8
	[ ! -e "$staging/apns.conf.old" ] || cp -p "$staging/apns.conf.old" "$place/apns.conf"
	[ ! -e "$staging/apns.p8.old" ] || cp -p "$staging/apns.p8.old" /etc/porchlight/apns.p8
	answers && echo "put back as it was" >&2
	exit 1
fi
REMOTE
echo "the server runs with the key: ask for a position from the app to see whether Apple accepts it"
