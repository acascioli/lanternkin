# Android app

For Android 14 or later. It uses no Google service, so it also works on phones without them, such as those with GrapheneOS.

| Folder | Content |
|---|---|
| `app/` | The app: screens, map, sensors, the service that works with the screen off |
| `kit/` | Identity, pairing, sending, pauses, the state of the others. Tested on the computer |
| `engine/` | Decides when to turn GPS on and when to send. Tested on the computer |
| `message/` | The encrypted message |

It behaves like the [iPhone app](../ios/README.md) and speaks to it. What is different:

- **Asking for a fresh location.** From an Android phone one can ask an iPhone. An Android phone cannot be asked yet: it sends its location on its own when it moves.
- **A notification that always stays.** Android demands it from an app that reads the location with the screen off.
- **How long GPS was on today** is not shown.

## Build

You need JDK 21 and the Android SDK with platform 37 and build tools 36.0.0. Write where the SDK is in `android/local.properties`, which git ignores:

```properties
sdk.dir=/path/to/Android/sdk
```

Then, from the root of the repository:

```bash
android/gradlew -p android :app:assembleDebug
adb install android/app/build/outputs/apk/debug/app-debug.apk
```

That is enough to try it. To give it to other people, change `applicationId` in `app/build.gradle.kts` and sign a release with a key of your own. Keep that key safe: without it nobody can install an update over the old version, and removing the app also removes the identity of the phone.

## Try it on the emulator

Start the [server on this machine](../ios/README.md#try-it-on-the-simulator), then let the emulator reach it:

```bash
adb reverse tcp:8790 tcp:8790
```

Debug builds accept a server on the same machine, and their "Scan the code" screen has a field to paste the code into. `tools/fake-phone` plays the other people, as on the iPhone.

The emulator has no sensor of significant motion and no network location, so there the app notices a departure later than on a real phone. A place is given with:

```bash
adb emu geo fix 12.4922 41.8902
```

## On the phone

The introduction asks for three things. Without the first the app sends nothing; without the others it sends late.

- **Location all the time**, precise. Android asks in two steps, and the second one is in its settings.
- **No battery limits**, or Android puts off the checks.
- **Notifications**, to be told when something stops working.

On GrapheneOS, turn on the network location in the settings of the phone, under Location: it uses much less battery than GPS. Without it the app uses only GPS and says so under Settings, "App status".

## Tests

```bash
android/gradlew -p android :message:test :engine:test :kit:test :app:lintDebug
```

`kit` is also tested against the real server of this repository, so it needs Go.

## Texts, characters, map styles

As on the iPhone, every text is written in both languages with `say("Pausa", "Pause")`. The characters come from [`figures/`](../figures) and the map styles from [`maps/`](../maps/README.md#styles): the two apps share them. The eye and the ring are written twice, in `app/src/main/assets/*.agsl` and in `ios/App/Resources/*.msl`: whoever changes one changes the other. When a library changes, update `app/src/main/assets/licenses.txt`.
