# Security

Lanternkin has had no independent security review.

## Report a problem

Please do not open a public issue. Use "Report a vulnerability" in the Security tab of this repository. There is one maintainer and no guaranteed time to answer.

## What it protects

- **The content of locations.** Position, time, accuracy, battery, movement and character are encrypted with `crypto_box` of libsodium for one recipient at a time. Whoever runs or steals the server cannot read them, and cannot forge them without the key of a phone. They can still learn something from the map: see below.
- **Who can see you.** Keys are exchanged only by QR code, in person. A share is active only after both phones confirm it, and either can end it alone.
- **Order of messages.** A counter inside each message stops the server from showing a location again after a newer one. It starts over if you remove somebody and pair with them again: a dishonest server could then show an old location of theirs until the next one arrives.

## What it does not protect

- **Timing and relations.** The server knows which phones share with which, when each sends and when each is paused. From this its owner can tell when somebody is moving.
- **The area on the map.** Map tiles come from the same server, and the app asks for those around you and the people you look at. The configuration in this repository does not record these requests. An owner who changed it, or somebody who took over the server, could tell the area, to about a kilometre.
- **The age of a location, if the server lies.** The app computes it from the times given by the server. A dishonest one can hold a location back and pass it off as recent.
- **Network addresses.** The server sees them. It does not record them, but the provider of the machine could.
- **Past messages, if a key is stolen.** Keys do not change over time (no forward secrecy). Whoever takes the key of a phone, and has kept the encrypted messages it received or sent, can read them: its own past locations too.
- **Availability.** The server can withhold locations or refuse requests.
- **What others do with your location.** Whoever you share with can keep it or pass it on.
- **Who joins the server.** Every registered phone can invite others without asking its owner. They see nobody until somebody pairs with them.
- **The maps from strangers.** The map server asks for no password. Whoever knows its address can download from it, and read which areas are detailed. That tells roughly where your family lives, so choose a region or a country, not a few streets.
- **An unlocked phone**, or one controlled by somebody else. The optional lock covers the screen only.
- **Coercion.** Lanternkin is for adults who agree to share. It cannot tell whether somebody was forced to.

The details are in [`protocol/README.md`](protocol/README.md).
