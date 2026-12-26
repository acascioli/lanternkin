# The work of others

## In this repository

| What | Where | License |
|---|---|---|
| Almendra, typeface | `ios/App/Resources/Fonts`, `android/app/src/main/res/font` | SIL Open Font License 1.1, in the first folder |
| Map styles, made from [Protomaps Basemaps](https://github.com/protomaps/basemaps) | `ios/App/Resources/Styles` | BSD-3-Clause. Tile schema from [Tilezen](https://github.com/tilezen/vector-datasource): MIT |
| Noto Sans, typeface, in the pieces the map reads | `ios/App/Resources/Demo/maps/fonts` | SIL Open Font License 1.1 |
| Central Rome, from [OpenStreetMap](https://www.openstreetmap.org/copyright) data | `ios/App/Resources/Demo/maps/italy` | Open Database License 1.0. Written by `maps/build-demo.mjs` |
| Gradle wrapper | `android/gradlew*`, `android/gradle/wrapper` | Apache-2.0 |

The full texts of what is inside the iPhone app are in `ios/App/Resources/licenses.txt`, and of the Android app in `android/app/src/main/assets/licenses.txt`. The apps show them under Settings, "Licenses".

## Downloaded when you build or install

| What | Used by | License |
|---|---|---|
| [MapLibre Native](https://github.com/maplibre/maplibre-native) | iPhone and Android apps | BSD-2-Clause, and others for its parts |
| [Swift Sodium](https://github.com/jedisct1/swift-sodium), [libsodium](https://github.com/jedisct1/libsodium) | iPhone app | ISC |
| [golang.org/x/crypto](https://pkg.go.dev/golang.org/x/crypto) | Server | BSD-3-Clause |
| [modernc.org/sqlite](https://pkg.go.dev/modernc.org/sqlite) and its dependencies | Server | BSD-3-Clause and MIT |
| [Kotlin libsodium bindings](https://github.com/ionspin/kotlin-multiplatform-libsodium) | Android | Apache-2.0 |
| [AndroidX and Jetpack Compose](https://developer.android.com/jetpack), [Kotlin](https://github.com/JetBrains/kotlin), [kotlinx.serialization](https://github.com/Kotlin/kotlinx.serialization), [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) | Android app | Apache-2.0 |
| [ZXing](https://github.com/zxing/zxing) | Android app, reads the QR codes | Apache-2.0 |
| [Caddy](https://github.com/caddyserver/caddy) | Server | Apache-2.0 |
| [go-pmtiles](https://github.com/protomaps/go-pmtiles) | Map server | BSD-3-Clause |
| [Noto Sans](https://github.com/notofonts), typeface | Map server | SIL Open Font License 1.1 |
| [MapLibre style specification](https://github.com/maplibre/maplibre-style-spec) | Check of the map styles | ISC |

## Data

Maps are made from [OpenStreetMap](https://www.openstreetmap.org/copyright) data, under the Open Database License. The credit must stay visible on the map.

The apps and services named in the app (Apple Maps, Google Maps, Waze, HERE WeGo) belong to their owners and are not connected with this project.
