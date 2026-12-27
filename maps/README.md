# Maps

Maps are on the same server as the locations, so no map company learns which areas are looked at. The server receives these requests and does not record them. The data comes from OpenStreetMap, already in the format of [Protomaps](https://protomaps.com).

| Area | Detail |
|---|---|
| The boxes you choose | Down to streets and buildings. Italy, for example, is about 5 GB |
| Rest of the world | Cities, main roads and borders only, 45 MB |

## Installation

After the [server](../server/README.md), from your computer, in the root of the repository:

```bash
maps/deploy/install-maps.sh root@<machine> <host name> <west,south,east,north>...
```

[The guide](../GUIDE.md#3-choose-the-maps) says how to find the numbers, with the weight of some countries. Up to 20 boxes can be given. The command says how much they weigh, and stops if there is no room. It wants the new map and 1 GB to fit beside the old one.

The first map takes a while to download. After that they are updated once a month.

Run it again with other boxes to change the area, or without boxes to update only the programs. The area is kept on the machine in `/etc/porchlight-maps/area`. If the map there is still that of another area, because a download failed, the command starts it again. Servers installed before December 2026 have Italy, until they are given something else: for those, first run `server/deploy/install.sh` again, which lets the apps read the area.

## How the apps know the area

`https://<host name>/maps/area.json` holds the boxes:

```json
{"boxes":[[-10.7,51.4,-5.3,55.5]]}
```

The apps ask for it when they are opened. It takes the place of `{bounds}` and `{area}` in the styles: inside the area everything comes from the detailed map, outside from that of the world. If the server has no such file, it is an older one, and the area is Italy. For the same reason the detailed map is called "italy" in the addresses, wherever it is.

## Styles

`build-styles.mjs` writes the three styles of the app, `check-styles.mjs` compares them with the official specification:

```bash
npm --prefix maps ci
node maps/build-styles.mjs
node maps/check-styles.mjs
```

The names on the map use Noto Sans, under the SIL Open Font License. The credit to OpenStreetMap must stay visible on the map: the license of the data asks for it.

## The map inside the app

Whoever opens the app without a code can try it with made-up people. That map is in the app itself, so nothing is asked to any server. It is central Rome, about 6 MB without the house numbers, and `build-demo.mjs` writes it again from the public map of the world (it needs `go-pmtiles`):

```sh
PMTILES=/path/to/go-pmtiles node maps/build-demo.mjs
```
