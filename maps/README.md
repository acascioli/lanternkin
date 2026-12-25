# Maps

Maps are on the same server as the locations, so no map company learns which areas are looked at. The server receives these requests and does not record them. The data comes from OpenStreetMap, already in the format of [Protomaps](https://protomaps.com).

| Area | Detail |
|---|---|
| Italy | Down to streets and buildings, about 5 GB |
| Rest of the world | Cities, main roads and borders only, 45 MB |

## Installation

After the [server](../server/README.md), from your computer, in the root of the repository:

```bash
maps/deploy/install-maps.sh root@<machine> <host name>
```

The first map takes a while to download. After that they are updated once a month. The new map is downloaded beside the old one, and an update starts only with 8 GB free: allow about 15 GB in all.

## Another country

1. Change the box in `deploy/update-maps.sh` (`italy=`, west, south, east, north), and the checks below it: the three tiles named after Italian cities and the smallest size accepted.
2. Put the same box in `build-styles.mjs` (`ITALY`).
3. Write the styles again and build the app:

```bash
npm --prefix maps ci
node maps/build-styles.mjs
node maps/check-styles.mjs
```

The files keep the name "italy", which appears only in addresses.

## Styles

`build-styles.mjs` writes the three styles of the app, `check-styles.mjs` compares them with the official specification. The names on the map use Noto Sans, under the SIL Open Font License. The credit to OpenStreetMap must stay visible on the map: the license of the data asks for it.
