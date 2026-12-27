#!/bin/sh
# Installs or updates the map server on the machine prepared by
# server/deploy/install.sh, which also holds the /maps/ part of the Caddyfile.
# Run from your computer: install-maps.sh <ssh target> <host name> [<box>...]
#
# The boxes say where the map is detailed, each as west,south,east,north in degrees:
# 6.5,35.3,18.7,47.2 is Italy. Run it again with other boxes to change them, or
# without to keep those already there.
set -eu
[ $# -ge 2 ] || { echo "usage: install-maps.sh <ssh target> <host name> [<west,south,east,north>...]" >&2; exit 2; }
target=$1
host=$2
shift 2
case $host in *[!a-z0-9.-]*|'') echo "invalid host name" >&2; exit 2 ;; esac

pmtiles=https://github.com/protomaps/go-pmtiles/releases/download/v1.31.2/go-pmtiles_1.31.2_Linux_x86_64.tar.gz
pmtiles_sha=3ed7dbf4ec2e6dfe5e25b6f70d1ffc932729f93c86db353bf514dd71010a312f
# Noto Sans, SIL Open Font License.
fonts_commit=028c18f713baecad011301ff7a69acc39bcc2ae7
fonts=https://codeload.github.com/protomaps/basemaps-assets/tar.gz/$fonts_commit

here=$(cd "$(dirname "$0")" && pwd)
# Only numbers, commas and points get past this: the boxes are written in a command below.
[ $# -eq 0 ] || "$here/update-maps.sh" check "$@" >/dev/null
# Not every system has the first.
sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }
build=$(mktemp -d)
trap 'rm -r "$build"' EXIT
mkdir "$build/send" "$build/pmtiles" "$build/assets"
curl -fsSL -o "$build/pmtiles.tar.gz" "$pmtiles"
echo "$pmtiles_sha  $build/pmtiles.tar.gz" | sha256 -c - >/dev/null
tar -xzf "$build/pmtiles.tar.gz" -C "$build/pmtiles" pmtiles
curl -fsSL -o "$build/assets.tar.gz" "$fonts"
tar -xzf "$build/assets.tar.gz" -C "$build/assets" --strip-components 1
for font in "Noto Sans Regular" "Noto Sans Medium" "Noto Sans Italic"; do
	[ -s "$build/assets/fonts/$font/0-255.pbf" ] || { echo "font $font missing" >&2; exit 1; }
done
COPYFILE_DISABLE=1 tar --no-xattrs -czf "$build/send/fonts.tar.gz" -C "$build/assets/fonts" \
	"Noto Sans Regular" "Noto Sans Medium" "Noto Sans Italic" OFL.txt
cp "$build/pmtiles/pmtiles" "$here/update-maps.sh" "$here"/porchlight-maps* "$build/send/"

staging=$(ssh "$target" 'mktemp -d')
scp -q "$build"/send/* "$target:$staging/"
ssh "$target" "staging=$staging host=$host sh -s -- $*" <<'REMOTE'
set -eu
trap 'rm -r "$staging"' EXIT
if [ $# -eq 0 ] && [ ! -s /etc/porchlight-maps/area ] && [ ! -e /var/lib/porchlight-maps/italy.pmtiles ]; then
	echo "say where the map must be detailed: <west,south,east,north>, as in 6.5,35.3,18.7,47.2 for Italy" >&2
	exit 2
fi
if [ $# -gt 0 ] && ! grep -q /maps/area.json /etc/caddy/Caddyfile; then
	echo "this server cannot tell the apps its area yet: first run server/deploy/install.sh again" >&2
	exit 1
fi
getent passwd porchlight-maps >/dev/null || useradd --system --home-dir /nonexistent --shell /usr/sbin/nologin --user-group porchlight-maps
install -d -m 755 /opt/porchlight-maps
install -m 755 "$staging/pmtiles" /opt/porchlight-maps/pmtiles.new
mv /opt/porchlight-maps/pmtiles.new /opt/porchlight-maps/pmtiles
install -m 755 "$staging/update-maps.sh" /opt/porchlight-maps/
rm -rf /opt/porchlight-maps/fonts.new
install -d -m 755 /opt/porchlight-maps/fonts.new
tar -xzf "$staging/fonts.tar.gz" -C /opt/porchlight-maps/fonts.new --no-same-owner
chmod -R u=rwX,go=rX /opt/porchlight-maps/fonts.new
rm -rf /opt/porchlight-maps/fonts
mv /opt/porchlight-maps/fonts.new /opt/porchlight-maps/fonts
install -m 644 "$staging"/porchlight-maps* /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now porchlight-maps-update.timer 2>/dev/null
systemctl enable porchlight-maps.service 2>/dev/null
[ ! -e /var/lib/porchlight-maps/italy.pmtiles ] || systemctl restart porchlight-maps.service
if [ $# -gt 0 ]; then
	install -d -o porchlight-maps -g porchlight-maps -m 755 /var/lib/porchlight-maps
	# What a download has already brought would be counted as room that is missing.
	was=$(systemctl show -p ActiveState --value porchlight-maps-update.service)
	# It would warn that the timer is still active, as it has to be.
	systemctl stop --quiet porchlight-maps-update.service
	rm -f /var/lib/porchlight-maps/new-*
	echo "weighing the area"
	if ! size=$(runuser -u porchlight-maps -- /opt/porchlight-maps/update-maps.sh size "$@"); then
		[ "$was" != activating ] || systemctl start --no-block porchlight-maps-update.service
		exit 1
	fi
	install -d -m 755 /etc/porchlight-maps
	echo "$*" >/etc/porchlight-maps/area.new
	mv /etc/porchlight-maps/area.new /etc/porchlight-maps/area
fi
# Also when an earlier download has failed, and the map is still that of another area.
has_area() {
	[ -e /var/lib/porchlight-maps/italy.pmtiles ] || return 1
	[ -s /etc/porchlight-maps/area ] || return 0
	# One word for each box.
	# shellcheck disable=SC2046
	/opt/porchlight-maps/update-maps.sh check $(cat /etc/porchlight-maps/area) | cmp -s - /var/lib/porchlight-maps/area.json
}
if [ $# -gt 0 ] || ! has_area; then
	systemctl reset-failed porchlight-maps-update.service 2>/dev/null || true
	systemctl restart --no-block porchlight-maps-update.service
	echo "map on its way${size:+, $size}: follow it on the machine with journalctl -u porchlight-maps-update -f"
	echo "when it has arrived, https://$host/maps/area.json shows its area"
else
	echo "map server updated: the map is already there"
fi
REMOTE
