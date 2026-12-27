#!/bin/sh
# Installs or updates the server on a Debian machine that already runs Caddy.
# Run from your computer: install.sh <ssh target> <host name>
# It replaces /etc/caddy/Caddyfile: the machine must not serve other sites.
# When the new version does not answer, the previous one is put back.
set -eu
[ $# -eq 2 ] || { echo "usage: install.sh <ssh target> <host name>" >&2; exit 2; }
target=$1
host=$2
case $host in *[!a-z0-9.-]*|'') echo "invalid host name" >&2; exit 2 ;; esac

here=$(cd "$(dirname "$0")" && pwd)
build=$(mktemp -d)
trap 'rm -r "$build"' EXIT
(cd "$here/.." && go test ./... >/dev/null && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o "$build/server" .)
sed "s/^SERVER_HOST /$host /" "$here/Caddyfile" > "$build/Caddyfile"
cp "$here/porchlight.service" "$here/porchlight-backup.service" "$here/porchlight-backup.timer" "$build/"

staging=$(ssh "$target" 'mktemp -d')
scp -q "$build"/* "$target:$staging/"
ssh "$target" "staging=$staging sh -s" <<'REMOTE'
set -eu
trap 'rm -r "$staging"' EXIT
caddy validate --config "$staging/Caddyfile" --adapter caddyfile >/dev/null 2>&1 || { echo "Caddyfile not valid" >&2; exit 1; }
getent passwd porchlight >/dev/null || useradd --system --home-dir /nonexistent --shell /usr/sbin/nologin --user-group porchlight
install -d -m 755 /opt/porchlight
[ ! -e /opt/porchlight/server ] || cp -p /opt/porchlight/server /opt/porchlight/server.old
install -m 755 "$staging/server" /opt/porchlight/server.new
mv /opt/porchlight/server.new /opt/porchlight/server
install -m 644 "$staging/porchlight.service" "$staging/porchlight-backup.service" "$staging/porchlight-backup.timer" /etc/systemd/system/
systemctl daemon-reload
systemctl enable porchlight.service porchlight-backup.timer caddy 2>/dev/null

# Without a token the server must answer 401.
answers() {
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		sleep 1
		[ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8788/v1/shares)" != 401 ] || return 0
	done
	return 1
}
systemctl restart porchlight.service || true
if ! answers; then
	echo "the new version does not answer:" >&2
	journalctl -u porchlight.service -n 20 --no-pager -o cat >&2
	if [ -e /opt/porchlight/server.old ]; then
		mv /opt/porchlight/server.old /opt/porchlight/server
		systemctl restart porchlight.service || true
		answers && echo "previous version restored" >&2
	fi
	exit 1
fi
install -m 644 "$staging/Caddyfile" /etc/caddy/Caddyfile
systemctl restart porchlight-backup.timer caddy
for unit in porchlight-backup.timer caddy; do
	systemctl is-active --quiet "$unit" || { echo "$unit is not running" >&2; exit 1; }
done
REMOTE

# Caddy may need a while to obtain the first certificate.
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
	[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' "https://$host/v1/shares")" != 401 ] || { echo "running at https://$host"; exit 0; }
	sleep 5
done
echo "the server runs, but https://$host does not answer from here: check its DNS record, a new one can take an hour to be seen" >&2
exit 1
