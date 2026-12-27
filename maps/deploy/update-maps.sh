#!/bin/sh
# Downloads the current map of the chosen area, and a coarse one of the world, from
# the daily Protomaps builds. The old maps stay until the new ones pass every check.
#
#   update-maps.sh                 the area written in /etc/porchlight-maps/area
#   update-maps.sh size <box>...   how much it would weigh, without downloading it
#   update-maps.sh check <box>...  whether the boxes are written well
#
# A box is west,south,east,north in degrees, as in 6.5,35.3,18.7,47.2 for Italy.
set -eu
# In many languages awk wants a comma in the numbers, and would cut 18.7 to 18.
export LC_ALL=C
data=${DATA:-/var/lib/porchlight-maps}
pmtiles=${PMTILES:-/opt/porchlight-maps/pmtiles}
chosen=${AREA:-/etc/porchlight-maps/area}
builds=https://build-metadata.protomaps.dev/builds.json
# For the servers installed when there was nothing to choose.
italy=6.5,35.3,18.7,47.2

# boxes <area|region> <box>...: the same boxes for the apps, or as the shape to cut out.
boxes() {
	shape=$1
	shift
	printf '%s\n' "$@" | awk -v shape="$shape" -F , '
		function bad(why) { print "box " $0 ": " why > "/dev/stderr"; failed = 1; exit 1 }
		{
			if (NF != 4) bad("it needs four numbers with commas and no spaces: west,south,east,north")
			for (i = 1; i <= 4; i++) if ($i !~ /^-?[0-9]+(\.[0-9]+)?$/) bad($i " is not a number")
			if ($1 < -180 || $3 > 180 || $2 < -85 || $4 > 85) bad("outside the map")
			if ($1 + 0 >= $3 + 0) bad("west must be less than east. Across the 180th meridian, use two boxes")
			if ($2 + 0 >= $4 + 0) bad("south must be less than north")
			w = $1 + 0; s = $2 + 0; e = $3 + 0; n = $4 + 0
			if (shape == "area") one = "[" w "," s "," e "," n "]"
			else one = "[[[" w "," s "],[" e "," s "],[" e "," n "],[" w "," n "],[" w "," s "]]]"
			all = all (NR > 1 ? "," : "") one
		}
		END {
			if (failed) exit 1
			if (NR > 20) { print "more than 20 boxes" > "/dev/stderr"; exit 1 }
			if (shape == "area") print "{\"boxes\":[" all "]}"
			else print "{\"type\":\"MultiPolygon\",\"coordinates\":[" all "]}"
		}'
}

find_build() {
	latest=$(curl -fsS --max-time 60 "$builds" | tr '}' '\n' | grep '"key":"[0-9]*\.pmtiles"' | tail -n 1)
	key=$(printf '%s' "$latest" | sed 's/.*"key":"\([0-9]*\.pmtiles\)".*/\1/')
	version=$(printf '%s' "$latest" | sed 's/.*"version":"\([0-9.]*\)".*/\1/')
	case $key in [0-9]*.pmtiles) ;; *) echo "no build found" >&2; exit 1 ;; esac
	# The styles inside the apps are written for version 4.
	case $version in 4.*) ;; *) echo "build $key has version $version: the styles need 4" >&2; exit 1 ;; esac
}

# megabytes <region file>: the weight of that area.
megabytes() {
	if ! said=$("$pmtiles" extract --dry-run "https://build.protomaps.com/$key" /dev/null --region="$1" 2>&1); then
		echo "$said" >&2
		return 1
	fi
	printf '%s\n' "$said" | awk '
		/for an archive size of/ {
			unit["B"] = 1e-6; unit["kB"] = 1e-3; unit["MB"] = 1; unit["GB"] = 1e3; unit["TB"] = 1e6
			if ($NF in unit) { printf "%d\n", $(NF - 1) * unit[$NF] + 0.5; found = 1 }
		}
		END { exit !found }' || { echo "the size of the area is not known" >&2; return 1; }
}

# weigh <region file>: sets size, and stops where there is nothing or no room.
weigh() {
	size=$(megabytes "$1")
	# Swapped numbers often fall in the sea.
	[ "$size" -ge 1 ] || { echo "there is almost nothing in this area: is the order west,south,east,north?" >&2; exit 1; }
	# The old map stays until the end, so it is not counted as free. 1 GB is left to the machine.
	needed=$((size + size / 20 + 1100))
	free=$(df -Pk "$data" | awk 'NR == 2 { printf "%d", $4 / 1000 }')
	[ "$free" -gt "$needed" ] || { echo "the area weighs $size MB: it needs $needed MB free, and there are $free" >&2; exit 1; }
}

case ${1:-} in
check)
	shift
	boxes area "$@"
	exit
	;;
size)
	shift
	region=$(mktemp)
	trap 'rm -f "$region"' EXIT
	boxes region "$@" >"$region"
	find_build
	weigh "$region"
	echo "$size MB"
	exit
	;;
'') ;;
*)
	echo "usage: update-maps.sh [size|check <west,south,east,north>...]" >&2
	exit 2
	;;
esac

cd "$data"
rm -f new-*.pmtiles new-*.json
trap 'rm -f "$data"/new-*.pmtiles "$data"/new-*.json' EXIT
# Without this a stop leaves behind what was downloaded.
trap 'exit 1' INT TERM

wanted=$italy
[ ! -s "$chosen" ] || wanted=$(cat "$chosen")
# One word for each box.
# shellcheck disable=SC2086
boxes area $wanted >new-area.json
# shellcheck disable=SC2086
boxes region $wanted >new-region.json
find_build
weigh new-region.json
echo "map of $key: $size MB"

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
extract new-italy.pmtiles --region=new-region.json

# tile <file> <z> <x> <y>: that tile must be there, and not nearly empty.
tile() {
	bytes=$("$pmtiles" tile "$1" "$2" "$3" "$4" | wc -c)
	[ "$bytes" -gt 2000 ] || { echo "$1: tile $2/$3/$4 has $bytes bytes" >&2; exit 1; }
}
"$pmtiles" verify new-world.pmtiles
"$pmtiles" verify new-italy.pmtiles
tile new-world.pmtiles 5 17 11   # central Italy
tile new-world.pmtiles 5 28 12   # Japan
# The same area does not lose half of its weight in a month.
if [ -e italy.pmtiles ] && [ -e area.json ] && cmp -s area.json new-area.json; then
	before=$(du -k italy.pmtiles | cut -f 1)
	now=$(du -k new-italy.pmtiles | cut -f 1)
	[ "$now" -gt $((before / 2)) ] || { echo "the new map has $now KB, the old one $before" >&2; exit 1; }
fi

# The name "italy" is in the addresses that the apps ask for, whatever the area.
chmod 644 new-*.pmtiles new-area.json
mv new-world.pmtiles world.pmtiles
mv new-italy.pmtiles italy.pmtiles
mv new-area.json area.json
echo "maps of $key installed"
