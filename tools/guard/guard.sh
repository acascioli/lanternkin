#!/bin/bash
# Keeps the backups of the server on this Mac too, and warns when the server
# stops answering. launchd runs it every hour: see README.md.
# Usage: guard.sh <config> [--test], where config sets TARGET, HOST and DIR.
set -u
umask 077
# shellcheck disable=SC1090
. "$1" || exit 2
state=$DIR/.state
mkdir -p "$state" || exit 2
pattern='^backup-[0-9]{8}T[0-9]{6}Z\.db$'
remote=/var/lib/porchlight/backups

say() {
	osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "Lanternkin"' -e 'end run' "$1"
}
# The same trouble with the copies is told once a day. What could not be shown is told again.
trouble() {
	today=$(date +%F)
	[ "$(cat "$state/told" 2>/dev/null)" != "$today" ] || return 0
	say "$1" && echo "$today" >"$state/told"
}
# The name of a backup made then, for example -2d.
name() { date -u -v"$1" +backup-%Y%m%dT%H%M%SZ.db; }
# A name from the future would hide every later backup.
newest() { grep -E "$pattern" | awk -v last="$(name +1d)" '$0 <= last' | sort | tail -1; }

if [ "${2:-}" = --test ]; then
	say "Test: notifications arrive." || { echo "the notification cannot be shown" >&2; exit 1; }
	ssh -o BatchMode=yes -o ConnectTimeout=20 "$TARGET" ls -1 $remote >/dev/null || { echo "the backups cannot be read" >&2; exit 1; }
	echo "look for the notification: if there is none, allow it in System Settings"
	exit 0
fi

# Without a token the server answers 401. A single failure can be chance.
if [ "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "https://$HOST/v1/shares")" = 401 ]; then
	rm -f "$state/failed"
	[ ! -e "$state/down" ] || { say "The server answers again." && rm "$state/down"; }
# Away from any network, or behind a login page, nothing can be said about it.
elif curl -s -m 10 http://captive.apple.com/hotspot-detect.html | grep -q Success; then
	if [ ! -e "$state/failed" ]; then
		touch "$state/failed"
	elif [ ! -e "$state/down" ]; then
		say "The server does not answer: locations are not updated." && touch "$state/down"
	fi
fi

# Backups can be read also when the server does not answer. A failed connection
# is tried again in an hour: what matters is how old the last copy is.
have=$(ls -1 "$DIR" | newest)
if [[ "$have" < "$(name -20H)" ]] && names=$(ssh -o BatchMode=yes -o ConnectTimeout=20 "$TARGET" ls -1 $remote); then
	last=$(newest <<<"$names")
	new=$state/incoming.db
	rm -f "$new"
	if [ -n "$last" ] && [ "$last" != "$have" ] && scp -q -o BatchMode=yes "$TARGET:$remote/$last" "$new"; then
		if [ "$(sqlite3 -readonly "$new" 'PRAGMA integrity_check; SELECT count(*) >= 0 FROM devices; SELECT count(*) FROM positions;' 2>/dev/null | tr '\n' ' ')" = "ok 1 0 " ]; then
			chmod 600 "$new"
			mv "$new" "$DIR/$last"
		else
			trouble "The latest backup of the server is not valid: it was not kept."
		fi
	fi
	rm -f "$new"
fi

# Before the first copy the age is counted from the first run.
[ -e "$state/since" ] || name -0d >"$state/since"
have=$(ls -1 "$DIR" | newest)
if [[ "${have:-$(cat "$state/since")}" < "$(name -2d)" ]]; then
	trouble "No backup of the server has reached this Mac for more than two days."
	# If the server stops saving, the old copies stay.
	exit 0
fi
[ -n "$have" ] || exit 0
limit=$(name -90d)
ls -1 "$DIR" | grep -E "$pattern" | while read -r old; do
	[[ "$old" < "$limit" ]] && rm "$DIR/$old"
done
exit 0
