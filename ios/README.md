# iPhone app

| Folder | Content |
|---|---|
| `App/` | The app: screens, map, sensors |
| `PorchlightKit/` | Identity, pairing, sending, pauses, the state of the others. Tested on the Mac |
| `EngineCore/` | Decides when to turn GPS on and when to send. Tested on the Mac |
| `SealedMessage/` | The encrypted message |

## Build

You need a Mac with Xcode (tested with 27.3) and [XcodeGen](https://github.com/yonaskolb/XcodeGen). From the root of the repository:

```bash
cp ios/App/Local.example.xcconfig ios/App/Local.xcconfig
xcodegen --spec ios/App/project.yml
open ios/App/Porchlight.xcodeproj
```

For the simulator this is enough. For an iPhone:

1. Put your Apple team in `ios/App/Local.xcconfig`, which git ignores.
2. App identifiers are unique at Apple, so replace `app.porchlightmap` with your own in `App/project.yml`, `App/Sources/AppModel.swift` and `release.sh`, then run `xcodegen` again.
3. With a free Apple account, remove the line `aps-environment` from `App/project.yml`: Apple does not let it sign apps that receive notifications. Nobody can then ask that phone for a fresh location.

Asking for a fresh location works only between apps installed through TestFlight: see the [server](../server/README.md#asking-for-a-fresh-location).

## Try it on the simulator

`tools/local-server/run.mjs` starts the server on this Mac and prints the code of the first phone. It needs Node and Go. Maps are taken from a server that already has them. Without `MAPS` everything works on an empty background:

```bash
MAPS=https://<a server with maps> node tools/local-server/run.mjs /tmp/porchlight
```

The simulator has no camera: in debug builds the "Scan the code" screen has a field to paste the code into. `tools/fake-phone` plays the other people, with made-up locations:

```bash
swift run --package-path tools/fake-phone FakePhone /tmp/anna scan Anna '<code printed by the server>'
swift run --package-path tools/fake-phone FakePhone /tmp/anna code
```

Paste the second code into the app, which then shows its own. Read it with the made-up phone and send a location:

```bash
swift run --package-path tools/fake-phone FakePhone /tmp/anna scan Anna '<code shown by the app>'
swift run --package-path tools/fake-phone FakePhone /tmp/anna send 41.8902 12.4922 30 still 80
```

Without a command it prints all the others.

## First phone

With the server installed, this shows the code to scan in a window of the Mac. It is valid for one hour and one use. [`server/deploy/first-code.sh`](../GUIDE.md#5-connect-the-first-phone) draws it in the terminal, also on Linux:

```bash
swift tools/first-phone/show.swift root@<machine> https://<host name>
```

## TestFlight

You need your Apple account in Xcode and an app record on App Store Connect. Change `CURRENT_PROJECT_VERSION` in `App/project.yml` before every upload. It must begin with the date, because the app uses it to say when a version expires: each lasts 90 days.

```bash
ios/release.sh          # builds the signed package
ios/release.sh upload   # builds and uploads it
```

## Tests

```bash
swift test --package-path ios/EngineCore
swift test --package-path ios/PorchlightKit
swift test --package-path ios/SealedMessage
```

`PorchlightKit` is also tested against the real server of this repository, so it needs Go.

## Texts

The app speaks English and Italian. Both are written together, with `say("Pausa", "Pause")` in the screens and `language("Pausa", "Pause")` in `PorchlightKit`: if one is missing, it does not compile. This finds texts written outside these pairs:

```bash
node ios/check-texts.mjs
```

The permission questions of iOS are in `App/project.yml` in English and in `App/Resources/it.lproj` in Italian.

## Characters

The drawings in `App/Resources/Assets.xcassets/Figures` are written by `figures/figures.mjs`. Do not edit them by hand:

```bash
node figures/build.mjs
```

They are original. Do not add characters from films, books or games: they are protected even when drawn again.

The styles of the map are generated too: see [`maps/`](../maps/README.md#styles). When a library changes, update `App/Resources/licenses.txt`.
