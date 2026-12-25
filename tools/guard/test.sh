#!/bin/bash
# Tests guard.sh with false network commands. Run: tools/guard/test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
mkdir "$work/bin" "$work/remote"
failures=0

fake() { printf '#!/bin/bash\n%s\n' "$2" >"$work/bin/$1"; chmod +x "$work/bin/$1"; }
fake curl 'case "$*" in
	*captive.apple.com*) [ ! -e "$W/offline" ] && echo Success ;;
	*) if [ -e "$W/down" ]; then printf 000; exit 7; else printf 401; fi ;;
esac'
fake ssh '[ ! -e "$W/nossh" ] || exit 255; ls -1 "$W/remote"'
fake scp '[ ! -e "$W/nossh" ] && [ ! -e "$W/noscp" ] || exit 255; for a in "$@"; do from=$to; to=$a; done; cp "$W/remote/${from##*/}" "$to"'
fake osascript '[ ! -e "$W/mute" ] || exit 1; for a in "$@"; do last=$a; done; echo "$last" >>"$W/said"'
printf 'TARGET=root@server\nHOST=example.org\nDIR=%q\n' "$work/copies" >"$work/config"

run() { W=$work PATH="$work/bin:$PATH" "$here/guard.sh" "$work/config" "$@"; }
name() { date -u -v"$1" +backup-%Y%m%dT%H%M%SZ.db; }
backup() {
	sqlite3 "$work/remote/$1" "CREATE TABLE devices (id); CREATE TABLE positions (box); INSERT INTO devices VALUES (1); ${2:-}"
}
reset() { rm -rf "$work/copies" "$work/said" "$work/down" "$work/offline" "$work/nossh" "$work/noscp" "$work/mute" "$work/remote"; mkdir "$work/remote"; }
said() { [ -e "$work/said" ] && wc -l <"$work/said" | tr -d ' ' || echo 0; }
copies() { ls -1 "$work/copies" 2>/dev/null | wc -l | tr -d ' '; }
want() { [ "$2" = "$3" ] || { echo "FAILED $1: got $2, want $3"; failures=$((failures + 1)); }; }

reset; backup "$(name -1H)"; run; run
want "a good copy is kept once" "$(copies)" 1
want "a good copy is silent" "$(said)" 0
want "only I can read it" "$(stat -f %Lp "$work/copies/$(ls "$work/copies")")" 600

reset; backup "$(name -1H)"; touch "$work/down"; run
want "one failure is not told" "$(said)" 0
run; run; run
want "a stopped server is told once" "$(said)" 1
rm "$work/down"; run; run
want "the return is told once" "$(said)" 2

reset; backup "$(name -1H)"; touch "$work/down" "$work/offline"; run; run; run
want "a Mac without network says nothing" "$(said)" 0

reset; echo broken >"$work/remote/$(name -1H)"; run; run
want "a damaged copy is not kept" "$(copies)" 0
want "a damaged copy is told once a day" "$(said)" 1

reset; backup "$(name -1H)" "INSERT INTO positions VALUES (1);"; run
want "a copy with positions is not kept" "$(copies)" 0

reset; backup "$(name -1H)" "DELETE FROM devices;"; run
want "a server without phones yet is fine" "$(copies)/$(said)" 1/0

reset; sqlite3 "$work/remote/$(name -1H)" "CREATE TABLE other (x);"; run
want "another database is not kept" "$(copies)" 0

reset; backup "$(name -3d)"; run; run
want "an old backup is kept" "$(copies)" 1
want "an old backup is told once a day" "$(said)" 1

reset; backup "$(name -1H)"; touch "$work/nossh"; run
want "a failed connection is not told at once" "$(said)" 0
name -3d >"$work/copies/.state/since"; run; run
want "no copy for days is told once a day" "$(said)" 1

reset; backup "$(name -1H)"; touch "$work/noscp"; run
want "an interrupted copy is not called damaged" "$(copies)/$(said)" 0/0

reset; run
want "a server that has not saved yet is fine" "$(said)" 0

reset; backup "$(name -1H)"; touch "$work/down"; run; run
want "a stopped server is still copied" "$(copies)/$(said)" 1/1

reset; backup "$(name -1H)"; touch "$work/down" "$work/mute"; run; run; rm "$work/mute"; run; run
want "what could not be shown is told later" "$(said)" 1

reset; mkdir "$work/copies"; backup "$(name -1H)"
cp "$work/remote/"* "$work/copies/backup-20991231T000000Z.db"; cp "$work/remote/"* "$work/remote/backup-20991230T000000Z.db"; run
want "a name from the future does not stop the copies" "$(copies)/$(said)" 2/0

reset; run --test >/dev/null
want "the trial shows a notification" "$?/$(said)" 0/1
touch "$work/nossh"; run --test >/dev/null 2>&1
want "the trial fails without the server" "$?" 1

reset; backup "$(name -1H)"; touch "$work/remote/zzz; rm -rf x"; run
want "strange names are ignored" "$(copies)" 1

reset; mkdir "$work/copies"; backup "$(name -1H)"
for days in 1 2 3 4 5 6 7 100 200; do cp "$work/remote/"* "$work/copies/$(name -"$days"d)"; done
touch "$work/copies/mine.txt"
rm "$work/copies/$(ls "$work/copies" | grep "$(date -u -v-1d +%Y%m%d)")"
run
want "copies older than 90 days go, the rest stays" "$(copies)" 8

[ $failures = 0 ] && echo "all passed"
exit $failures
