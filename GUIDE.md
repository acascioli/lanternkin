# Set up Lanternkin for your family

Lanternkin has no public server. One person in the family installs a server, chooses which maps it holds, and shows the first code. Everybody else only installs the app and scans a code.

This page goes from nothing to two phones that see each other. It is for whoever installs the server: you need to be at ease with a terminal.

1. [What you need](#1-what-you-need)
2. [Install the server](#2-install-the-server)
3. [Choose the maps](#3-choose-the-maps)
4. [Install the app](#4-install-the-app)
5. [Connect the first phone](#5-connect-the-first-phone)
6. [Add the others](#6-add-the-others)
7. [Afterwards](#7-afterwards)

## 1. What you need

- **A machine that is always on**, with Debian on x86-64 (Intel or AMD) and an address on the internet. A small rented virtual server is enough. Use it for nothing else: the installation replaces its web configuration. The disk depends on [the maps](#3-choose-the-maps).
- **A host name**, such as `lamp.example.org`, with a DNS record that points to the machine. A subdomain of a domain you already have is fine.
- **Ports 80 and 443** reachable from the internet, and access over SSH as `root` with a key.
- **Your computer**, with Mac or Linux, `git` and [Go](https://go.dev/dl/) 1.21 or later. On Windows use [WSL](https://learn.microsoft.com/windows/wsl/install).
- **To put the app on an iPhone, a Mac with Xcode**, for as long as Lanternkin is not on the App Store. For Android any of these computers will do. Read [step 4](#4-install-the-app) before you rent a machine.

In the commands below, put your own host name in place of `lamp.example.org`.

## 2. Install the server

On the machine, once:

```bash
apt update && apt install -y caddy curl qrencode
```

On your computer:

```bash
git clone https://github.com/acascioli/lanternkin.git
cd lanternkin
server/deploy/install.sh root@lamp.example.org lamp.example.org
```

It compiles the server, copies it to the machine and starts it. The certificate for `https` is obtained by itself. At the end it says `running at https://lamp.example.org`. If it says that the address does not answer, the DNS record is probably too new: wait and run it again.

## 3. Choose the maps

The maps are on your server too, so no map company learns where your family is looking. The whole world is there with cities, main roads and borders. **Streets and buildings are only in the areas you choose**, because the whole world in detail weighs about 140 GB.

An area is a box, written as four numbers: `west,south,east,north`. To find yours:

1. open [openstreetmap.org/export](https://www.openstreetmap.org/export);
2. press "Manually select a different area" and drag the corners around the area;
3. read the numbers in the four fields: left is west, bottom is south, right is east, top is north. Two decimals are enough. You do not have to export anything.

Then, on your computer:

```bash
maps/deploy/install-maps.sh root@lamp.example.org lamp.example.org -10.7,51.4,-5.3,55.5
```

This example is Ireland. For more than one area, write the boxes one after the other with a space between them. The app opens on the first one. These are Switzerland and Corsica:

```bash
maps/deploy/install-maps.sh root@lamp.example.org lamp.example.org 5.9,45.8,10.5,47.9 8.4,41.3,9.7,43.1
```

Before downloading, it says how much the area weighs, and stops if the disk has no room. Some measures, from December 2026. A box also takes in part of the neighbouring countries:

| Area | Box | Weight |
|---|---|---|
| Corsica | `8.4,41.3,9.7,43.1` | 50 MB |
| Sicily | `12.3,36.6,15.7,38.4` | 140 MB |
| Ireland | `-10.7,51.4,-5.3,55.5` | 0.6 GB |
| Switzerland | `5.9,45.8,10.5,47.9` | 1.1 GB |
| California | `-124.5,32.5,-114.1,42.1` | 1.5 GB |
| Great Britain and Ireland | `-11,49.7,2,61` | 3.2 GB |
| Spain and Portugal | `-9.6,35.9,4.4,43.8` | 3.3 GB |
| Italy | `6.5,35.3,18.7,47.2` | 4.7 GB |
| Germany | `5.8,47.2,15.1,55.1` | 7.4 GB |
| France | `-5.2,41.3,9.6,51.1` | 9.6 GB |

Allow a little more than twice that weight on the disk: every month a new map is downloaded beside the old one, and replaces it only when it is complete.

**Anybody who knows the address of your server can read the boxes.** Choose a region or a country, not a box drawn around your house.

The download goes on by itself on the machine. When `https://lamp.example.org/maps/area.json` shows your boxes, the map is ready. If the download fails, the machine tries again every half hour, a few times. After that, run the same command without boxes: it starts again from there.

**To change the area later**, run the same command with other boxes. The phones notice the next time the app is opened.

## 4. Install the app

- **iPhone**, iOS 18 or later: Lanternkin is not on the App Store yet. Until it is, [build it](ios/README.md) on a Mac with your own Apple account.
- **Android**: see the table in the [README](README.md#status).

"Try it with made-up people", on the first screen, shows the app without any server.

At the first launch the app asks for your name, which only the people you add will see, and for the location. The phone asks in two steps: allow it first while using the app, then always. Leave the precise location on. If you stop at the first step, your location stops when you close the app.

## 5. Connect the first phone

On your computer:

```bash
server/deploy/first-code.sh root@lamp.example.org lamp.example.org
```

A QR code appears in the terminal. In the app press "Scan the code" and point the phone at it. If the camera does not read it, make the window wider or the text smaller: the code needs about 60 columns and 30 lines.

The code holds the address of your server and a key that works once, for one hour. There is no address to type and no password to remember. Clear the terminal afterwards. If the hour has passed, run the command again.

The app now shows your map.

## 6. Add the others

The server is not needed any more: every phone can invite the next one. The two people must be together.

1. On the phone already connected: Settings, "Add a person". It shows a code.
2. The new person installs the app, writes their name, and scans it.
3. Their phone shows a code too, and the first phone scans it.

Now the two see each other. Repeat it for every pair of people who want to see each other: adding somebody shows them your location, not that of your whole family.

## 7. Afterwards

- **"Refresh" on an iPhone.** Asking a phone for its location at once goes through Apple, which accepts it only from whoever publishes the app. It works if you [publish the app yourself](server/README.md#asking-for-a-fresh-location) with your own developer account. Otherwise the button is not there, and everything else works: phones send their location when they move, and when the app is opened.
- **Updates.** `git pull`, then the `install.sh` of step 2 again. For the maps, `install-maps.sh` without boxes keeps your areas. If a new version of the server does not start, the previous one is put back.
- **A lost phone, backups, limits:** see the [server](server/README.md).
- **What the server can and cannot see:** see [SECURITY.md](SECURITY.md).

### When something does not work

| What you see | What to check |
|---|---|
| "check its DNS record" at the end of step 2 | The host name must point to the machine, and ports 80 and 443 must be open, also in the control panel of the provider |
| The map is empty, or coarse where you live | Open `https://lamp.example.org/maps/area.json`: if the numbers are not in the order west, south, east, north, the map is that of another place, and `install-maps.sh` must be run again with the right boxes. If they are right, on the machine: `journalctl -u porchlight-maps-update -n 20`. The first download may still be going on, or your area may be outside the boxes. If it stopped, run `install-maps.sh` again without boxes |
| "first run server/deploy/install.sh again" | The server is older than the choice of the maps: repeat step 2, then this one |
| "there is almost nothing in this area" | The four numbers are probably in another order: west, south, east, north |
| The app does not accept the first code | It was already used, or an hour has passed: make another one |
| Somebody's location is old | On that phone: Settings, "App status". The usual reasons are the location not set to Always, and the app swiped away from the open ones |
