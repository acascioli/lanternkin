#!/bin/sh
# Downloads the current map of Italy, and a coarse one of the world, from the
# daily Protomaps builds. The old maps stay until the new ones pass every check.
set -eu
data=${DATA:-/var/lib/porchlight-maps}
pmtiles=${PMTILES:-/opt/porchlight-maps/pmtiles}
builds=https://build-metadata.protomaps.dev/builds.json
italy=6.5,35.3,18.7,47.2

cd "$data"
rm -f new-*.pmtiles
trap 'rm -f "$data"/new-*.pmtiles' EXIT

latest=$(curl -fsS --max-time 60 "$builds" | tr '}' '\n' | grep '"key":"[0-9]*\.pmtiles"' | tail -n 1)
key=$(printf '%s' "$latest" | sed 's/.*"key":"\([0-9]*\.pmtiles\)".*/\1/')
version=$(printf '%s' "$latest" | sed 's/.*"version":"\([0-9.]*\)".*/\1/')
case $key in [0-9]*.pmtiles) ;; *) echo "no build found" >&2; exit 1 ;; esac
# The styles inside the apps are written for version 4.
case $version in 4.*) ;; *) echo "build $key has version $version: the styles need 4" >&2; exit 1 ;; esac

free=$(df -Pk . | awk 'NR == 2 { print $4 }')
[ "$free" -gt 8000000 ] || { echo "less than 8 GB free" >&2; exit 1; }

# extract <file> <options>: pmtiles waits for ever when a connection hangs, so
# it starts again when the file has not grown for a minute.
extract() {
	file=$1
	shift
	for _ in 1 2 3 4 5 6; do
		rm -f "$file"
		"$pmtiles" extract --quiet "https://build.protomaps.com/$key" "$file" "$@" &
		job=$!
		before=-1
		while kill -0 "$job" 2>/dev/null; do
			sleep "${PATIENCE:-60}"
			now=$(du -k "$file" 2>/dev/null | cut -f 1)
			if [ "${now:-0}" = "$before" ] && kill "$job" 2>/dev/null; then
				echo "$file stopped at $before KB, starting again" >&2
			fi
			before=${now:-0}
		done
		if wait "$job"; then return 0; fi
	done
	echo "$file could not be downloaded" >&2
	exit 1
}
extract new-world.pmtiles --maxzoom=6
extract new-italy.pmtiles --bbox="$italy"

# tile <file> <z> <x> <y>: that tile must be there, and not nearly empty.
tile() {
	size=$("$pmtiles" tile "$1" "$2" "$3" "$4" | wc -c)
	[ "$size" -gt 2000 ] || { echo "$1: tile $2/$3/$4 has $size bytes" >&2; exit 1; }
}
"$pmtiles" verify new-world.pmtiles
"$pmtiles" verify new-italy.pmtiles
tile new-world.pmtiles 5 17 11   # central Italy
tile new-world.pmtiles 5 28 12   # Japan
tile new-italy.pmtiles 15 17519 12176   # Rome
tile new-italy.pmtiles 15 17220 11727   # Milan
tile new-italy.pmtiles 14 8800 6313     # Palermo
[ "$(stat -c %s new-italy.pmtiles)" -gt 3000000000 ] || { echo "map of Italy too small" >&2; exit 1; }

chmod 644 new-*.pmtiles
mv new-world.pmtiles world.pmtiles
mv new-italy.pmtiles italy.pmtiles
echo "maps of $key installed"
