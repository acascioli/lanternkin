# Lanternkin

See where your family is, with locations encrypted from phone to phone, on a server you run yourself. A short tour is at [lanternkin.alessandrocascioli.it](https://lanternkin.alessandrocascioli.it/).

<p>
  <img src="screenshots/map.png" width="240" alt="The map with three people on it, and a list of who is where">
  <img src="screenshots/person.png" width="240" alt="One person chosen: last signal, accuracy, battery, and buttons to refresh and get directions">
  <img src="screenshots/eye.png" width="240" alt="The same map in the Eye theme, dark and orange, with an eye at the top">
</p>

- **End-to-end encrypted.** Each location is encrypted on the phone, separately for every person who may see it. The server stores blocks it cannot read.
- **No accounts.** Phones are paired in person, by scanning a QR code. Names and keys never reach the server.
- **No history.** The server keeps only the latest location, for 7 days at most.
- **Your own maps.** Map tiles come from your server too, so no map company learns which areas you look at. Whoever runs the server [could](SECURITY.md#what-it-does-not-protect), if they recorded the requests.
- **Honest about age.** Every location shows the time of its last signal, and one that is late is marked.
- **Pause, or stop, at any time**, without asking anybody.

## Status

Early, and used by one family. Expect rough edges.

| Part | State |
|---|---|
| iPhone app (iOS 18 or later) | Works, tested through TestFlight |
| Server (Go, SQLite) | Works |
| Android app (Android 14 or later, no Google services) | Works on the emulator, not yet tried on a real phone |
| Maps | Any area of the world in detail, [chosen by whoever installs the server](GUIDE.md#3-choose-the-maps), and the rest coarsely |

**Nobody independent has reviewed the security of Lanternkin.** The design uses libsodium and is described in [`protocol/`](protocol/README.md), its limits in [SECURITY.md](SECURITY.md). Please read them before you rely on it.

There is no public app or public server. To use Lanternkin you build the app with your own Apple developer account and run your own server.

## Get started

**[The guide](GUIDE.md) goes step by step from nothing to two phones that see each other.** In short:

1. [Install the server](GUIDE.md#2-install-the-server) on a small Debian machine with a host name.
2. [Choose the maps](GUIDE.md#3-choose-the-maps) and install them on the same machine.
3. Build the app and install it: [on an iPhone](ios/README.md), directly or through TestFlight, or [on an Android phone](android/README.md).
4. [Show the first code](GUIDE.md#5-connect-the-first-phone) and scan it. From then on every phone can invite the next one.

The first screen of both apps also has "Try it with made-up people": a map of central Rome with three people who do not exist. It needs no server and sends nothing.

To look around without an iPhone, [run it all on a Mac](ios/README.md#try-it-on-the-simulator) with made-up people. Without a server that has the maps, they stand on an empty background.

## What is where

| Folder | Content |
|---|---|
| `protocol/` | The message format, the calls to the server and the QR codes, with test vectors shared by every language |
| `server/` | The server and its installation |
| `maps/` | The map server and the styles of the map |
| `ios/` | The iPhone app and its packages |
| `android/` | The Android app and its modules |
| `figures/` | The program that draws the characters |
| `tools/` | A local server, a made-up phone, a smoke test, the first code, backups on a Mac |

The app was called Porchlight until version 0.7. The old name remains where nobody reads it: identifiers, modules, folders on the server and the beginning of the QR codes. Changing those would break the phones and servers already in use.

## Tests

```bash
(cd server && go test ./...)
swift test --package-path ios/SealedMessage
swift test --package-path ios/EngineCore
swift test --package-path ios/PorchlightKit
android/gradlew -p android :message:test :engine:test :kit:test
```

They need Go, Xcode, JDK 21 and the Android SDK. `PorchlightKit` and `kit` are also tested against the real server, so they need Go too.

## Contributing

Issues and pull requests are welcome. Please keep to what the project promises: no accounts, no analytics, nothing readable by the server, no location in logs. Every text in the app is written in English and Italian. Do not copy code from projects under the GPL or AGPL, and do not add characters from films, books or games.

## License

Copyright 2026 acascioli. [Apache License 2.0](LICENSE). It covers the code, not the name Lanternkin or the app icon: if you distribute your own version, give it another name and icon.

The work of others and its licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors.
