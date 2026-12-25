#!/bin/sh
# Installs or updates the map server on the machine prepared by
# server/deploy/install.sh, which also holds the /maps/ part of the Caddyfile.
# Run from the Mac: install-maps.sh <ssh target> <host name>
# The first map takes a while: about 5 GB to download.
set -eu
[ $# -eq 2 ] || { echo "usage: install-maps.sh <ssh target> <host name>" >&2; exit 2; }
target=$1
host=$2

pmtiles=https://github.com/protomaps/go-pmtiles/releases/download/v1.31.2/go-pmtiles_1.31.2_Linux_x86_64.tar.gz
pmtiles_sha=3ed7dbf4ec2e6dfe5e25b6f70d1ffc932729f93c86db353bf514dd71010a312f
# Noto Sans, SIL Open Font License.
fonts_commit=028c18f713baecad011301ff7a69acc39bcc2ae7
fonts=https://codeload.github.com/protomaps/basemaps-assets/tar.gz/$fonts_commit

here=$(cd "$(dirname "$0")" && pwd)
build=$(mktemp -d)
trap 'rm -r "$build"' EXIT
mkdir "$build/send" "$build/pmtiles" "$build/assets"
curl -fsSL -o "$build/pmtiles.tar.gz" "$pmtiles"
echo "$pmtiles_sha  $build/pmtiles.tar.gz" | shasum -a 256 -c - >/dev/null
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
ssh "$target" "staging=$staging sh -s" <<'REMOTE'
set -eu
trap 'rm -r "$staging"' EXIT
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
if [ -e /var/lib/porchlight-maps/italy.pmtiles ]; then
	systemctl restart porchlight-maps.service
else
	systemctl start --no-block porchlight-maps-update.service
	echo "first map on its way: journalctl -u porchlight-maps-update -f"
fi
REMOTE
echo "maps installed on $host: check https://$host/maps/world/0/0/0.mvt when the first map is ready"
