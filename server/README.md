# Server

It keeps the latest encrypted location of each phone, for each person who may see it, and cannot read it. The calls are described in [`../protocol/README.md`](../protocol/README.md).

## Installation

If this is your first time, follow [the guide](../GUIDE.md): it also covers the maps and the phones. You need:

- a machine with **Debian** on x86-64, used for nothing else: the installation replaces the configuration of Caddy;
- ports 80 and 443 reachable from the internet, and SSH access as root with a key;
- a host name whose DNS record points to the machine;
- **Go** 1.21 or later on your own computer (Mac or Linux), where the server is compiled. It downloads the version in `go.mod` by itself.

On the machine, once:

```bash
apt update && apt install -y caddy curl qrencode
```

From your computer, in the root of the repository:

```bash
server/deploy/install.sh root@<machine> <host name>
```

The same command installs and updates. If a new version does not answer, the previous one is put back. Caddy obtains the certificate by itself.

Then install the [maps](../maps/README.md), or the app shows people on an empty background.

## Asking for a fresh location

Without this part everything works, but nobody can ask a phone for its location now, and the apps do not offer it. It needs an APNs key of the Apple developer account that publishes the app, limited to that app and to production: with an app published by somebody else it cannot work. The `.p8` file can be downloaded only once.

The service can talk only to its own machine and to Apple, so names must be resolved on the machine itself. If `/etc/resolv.conf` has no address that begins with 127, run `apt install systemd-resolved` there first.

Then, from your computer:

```bash
server/deploy/apns.sh root@<machine> <.p8 file> <key id> <team id> <app id>
```

Give your own app identifier as the last value. The key goes to `/etc/porchlight`, readable only by root, and systemd hands it to the service. The same command opens the way to Apple's network (`17.0.0.0/8`), which is otherwise closed. If the server does not start, everything is put back. Updates with `install.sh` do not touch it.

It works with apps installed through TestFlight. One installed directly from Xcode is registered with Apple's test service, which this server does not use.

To go back: `server/deploy/apns.sh root@<machine> remove`.

## Commands on the machine

Run them as the user `porchlight`, never as root, or the service can lose access to its own files.

A code for the first phone, valid for one hour and one use, is made from your computer, which draws it in the terminal:

```bash
server/deploy/first-code.sh root@<machine> <host name>
```

On a Mac, `tools/first-phone/show.swift` shows it in a window instead.

A lost or stolen phone: `list` shows the phones with their id, `remove` takes one away with its shares and locations. It takes effect at once:

```bash
runuser -u porchlight -- env DATABASE=/var/lib/porchlight/server.db /opt/porchlight/server list
runuser -u porchlight -- env DATABASE=/var/lib/porchlight/server.db /opt/porchlight/server remove <id>
```

The server knows no names: recognise a phone by the time of its last location and the number of its shares. When in doubt, each person can remove it in their own app.

## Limits

Each phone can make 120 requests in a row, then one a second. Beyond that it gets 503 and tries again later. Pausing, revoking and deleting have no limit.

Requests without a token are not limited, because each costs a few microseconds (`go test -run xxx -bench Stranger ./internal/api`). An attack with a lot of traffic is for the provider of the machine to stop.

Maps have no password and no limit: whoever knows the address can download them, and use up the traffic of the machine.

## Backups

Every night phones, shares and pauses are saved in `/var/lib/porchlight/backups`, without locations and without Apple addresses, which each phone sends again when the app is opened. They are kept for 14 days, on the same machine: [`tools/guard`](../tools/guard/README.md) copies them to a Mac too.

To restore one, put the name of its file in place of `<backup>`:

```bash
systemctl stop porchlight
rm -f /var/lib/porchlight/server.db /var/lib/porchlight/server.db-wal /var/lib/porchlight/server.db-shm
install -o porchlight -g porchlight -m 600 /var/lib/porchlight/backups/<backup> /var/lib/porchlight/server.db
systemctl start porchlight
```

Everything goes back to the time of the backup:

- locations return with the next update of each phone;
- shares revoked after the backup are active again, and must be revoked again;
- a phone deleted after the backup is listed again, without locations, until the others remove it;
- a pause started after the backup counts as ended until the phone connects and declares it again. Meanwhile there is no location of that phone to show;
- a phone registered after the backup needs a new invite.

## Development

```bash
go test -race ./...
```

After a change to the message format, write the test vectors again:

```bash
go run ./cmd/vectorgen > ../protocol/vectors.json
```
