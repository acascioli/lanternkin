# Messages and server

The specification shared by the server, the iPhone app and the Android app. The test vectors are in `vectors.json`, written by `server/cmd/vectorgen`. Those of the QR codes are in `pairing-vectors.json`.

## 1. Location message

### Plaintext

96 bytes, big-endian integers.

| Byte | Field |
|---|---|
| 0 | version = 1 |
| 1 | type = 1, location |
| 2 | state: 0 still, 1 moving |
| 3 | battery 0-100, 255 unknown |
| 4-19 | id of the sender |
| 20-35 | id of the recipient |
| 36-43 | counter, signed integer, never negative |
| 44-51 | time of the location, Unix seconds |
| 52-59 | time of sending, Unix seconds |
| 60-63 | latitude in ten-millionths of a degree, signed |
| 64-67 | longitude, as above |
| 68-71 | accuracy in metres |
| 72 | character of the sender, 0 none |
| 73-95 | reserved: zero when written, ignored when read |

**Character.** The figure that stands for the sender on the map of the others: 1 archmage, 2 ranger, 3 dwarf, 4 dragon, 5 space knight, 6 mech, 7 astronaut, 8 xeno, 9 cosmic horror, 10 hacker, 11 vigilante, 12 ronin. The numbers do not change and new ones are added at the end. An unknown number is not an error: it is kept, and the initial of the name is shown. Up to version 0.3 this byte was reserved, so it is 0 and whoever receives it ignores it.

### Encryption

`crypto_box_easy` of libsodium, with the public key of the recipient and the secret key of the sender. The nonce is 24 random bytes, new for each box. The box is `nonce + ciphertext`, always 136 bytes.

Public keys are exchanged only by QR code, in person. The server does not receive them.

### Counter

The sender uses `max(last + 1, current Unix milliseconds)` and saves it before sending. The recipient keeps the last counter accepted from each sender; before the first message it is -1.

If the counter were lost while the key remained, and the clock had been ahead, the recipients would discard every message as `replayed`. Therefore:

- counter, id and secret key are in the same item of the secure storage, left out of backups. If one is missing a new identity is created, and the QR codes are scanned again;
- if several processes send, such as the iPhone app and its extension, the counter is read and updated under a lock shared by all.

### Reading

The checks are made in this order. At the first that fails the message is discarded and the previous location stays.

| Check | Error |
|---|---|
| Length 136, usable key and authentic box | `damaged` |
| Version 1 and type 1 | `unsupported`: a newer app is needed |
| Expected sender and recipient | `misdirected` |
| State 0 or 1, battery 0-100 or 255, latitude within 90 degrees, longitude within 180, counter not negative | `invalid` |
| Counter higher than the last accepted | `replayed` |

`replayed` with the same counter is normal: the server returns the latest location even if it was already read.

## 2. Calls to the server

HTTPS, JSON. Ids (16 bytes), tokens and invites (32 bytes) are in lowercase hexadecimal; boxes in standard base64. Times are Unix seconds. Unknown fields in a request are an error.

All calls except registration need `Authorization: Bearer <token>`. The phone creates its own id and token; the server keeps only the SHA-256 digest of the token.

| Call | Request | Answer |
|---|---|---|
| `POST /v1/devices` | `{invite, id, token}` | 201; 200 if the same registration already succeeded |
| `DELETE /v1/devices/me` | | 204 |
| `POST /v1/invites` | | 201 `{invite, expiresAt}` |
| `GET /v1/shares` | | 200 `{now, shares: [{id, confirmedByMe, confirmedByPeer}]}` |
| `POST /v1/shares/{id}/confirm` | | 200 `{active}` |
| `DELETE /v1/shares/{id}` | | 204 |
| `PUT /v1/status` | `{order, state, seconds}` | 204 |
| `PUT /v1/positions` | `{order, positions: [{to, box}]}` | 200 `{notShared: [id]}` |
| `GET /v1/positions` | | 200 `{now, self, peers}` |
| `PUT /v1/wake` | `{token, alerts}` or `{token: null}` | 204 |
| `POST /v1/asks` | `{ids, alert}` | 200 `{now, asks: [{id, result, askedAt}]}` |

In `PUT /v1/status`, `seconds` is the length of the pause, from 1 second to 366 days. It is present only with `paused` and can be missing: the pause then has no end.

In `GET /v1/positions`:

- `self` is `{state, since, until}`;
- each element of `peers` is `{id, state, since, until, box, receivedAt}`; `box` and `receivedAt` are missing if there is no location;
- `state` is `active`, `paused` or `blocked` (no location permission); `until` is present only in a pause with an end.

In `PUT /v1/wake`:

- `token` is the address that Apple gives to the app, from 1 to 100 bytes in hexadecimal; `null` removes it;
- `alerts` says whether the person allows visible notifications; if missing it is `false`.

`POST /v1/asks` asks for a fresh location; with `alert` set to `true` it shows a notification to the person. `result` is:

| Value | Meaning |
|---|---|
| `sent` | Apple accepted the request. It does not mean that it reached the phone |
| `recent` | Already asked a short time ago, by anybody: that request counts, sent at `askedAt` |
| `unavailable` | Phone without a `token`, paused, without an active share, or without notifications if `alert` is `true`. The reason is not told |
| `failed` | The request was not sent |

`askedAt` is present only with `sent` and `recent`. It is the time of the server, like `now`: the request has been answered when a location arrives with `receivedAt` equal or later.

### Errors

Body `{"error": "<code>"}`.

| Status | Code | Meaning |
|---|---|---|
| 400 | `bad_request` | Request not valid |
| 401 | `unauthorized` | Token missing or unknown |
| 403 | `invalid_invite` | Invite unknown, expired or already used |
| 404 | `not_found` | Phone or call that does not exist |
| 409 | `device_exists` | Id already registered with another token |
| 409 | `out_of_order` | The server has already carried out a request with a higher number, given in `last` |
| 409 | `not_active` | The phone is paused or blocked: it must first declare itself active |
| 413 | `too_large` | Body over 64 KB, 1 KB for registration |
| 500 | `internal` | Fault of the server |
| 503 | `busy` | Too many requests from this phone: try again later. Never for pausing, revoking and deleting |

Caddy can answer by itself, for example with 502 during an update: the body is then not JSON.

### Rules

- **Invite:** valid once, for 10 minutes. One created from the command line, for the first phone, is valid for an hour.
- **Share:** active when both have confirmed. Each confirms after scanning the QR code of the other.
- **Revocation:** one side is enough. It deletes confirmations and locations in both directions.
- **Locations:** one for each pair of sender and recipient, the new one replaces the previous one. They expire after 7 days. `notShared` lists the recipients without an active share: their boxes are not kept.
- **Pause or missing permission:** they delete the locations sent by the phone. While they last, the server refuses new ones and does not show those of the others.
- **Requests for a location:** to the same phone, whoever makes them, one silent request every 20 minutes and one notification every 30. The phone answers at most once every 10 minutes, and does not answer while paused. When moving it does nothing: it is already sending.
- **Older server, or one without a key of Apple:** it answers 404 to `PUT /v1/wake` and `POST /v1/asks`. The app hides the requests. To find out without waking anybody it sends an empty list of `ids`, which a server with a key refuses with 400.
- **End of a pause:** the phone declares it with `PUT /v1/status`. When the time is up the server does not change the state by itself.

### Order of requests

A request abandoned by the phone can arrive after a more recent one. For this reason `PUT /v1/status` and `PUT /v1/positions` carry `order`, a number from 1 to 2^53 - 1 that grows with each request and each new attempt. It is computed like the counter of the messages, and can be the same one. The server refuses with `out_of_order` the numbers lower than the last one carried out.

After `out_of_order` the phone brings its own counter at least to `last`. Then it repeats the request with a new number if it still expresses what the person wants, otherwise it drops it. The other calls are made one at a time.

### Age of a location

The clocks of the phones can be wrong, so they are never compared with each other or with the clock of the server.

- **Age:** `(now - receivedAt) + max(0, time of sending - time of the location)`. The first two values come from the server, the other two from the sender.
- **Box already read:** the stored location is kept. With the same counter the age is computed again with `now`; with a lower counter `receivedAt` is ignored.
- **End of the pause of others:** `until - now` seconds are left, both from the server.
- **Between one reading and the next** the time that has passed is measured with the monotonic clock of the phone.

### Recovering after an error

- **Pause:** the app stops sending at once and repeats the request until it gets 204. Until then it says that the last location may still be visible. At each attempt it computes `seconds` again.
- **Deleting the phone:** a 401 to `DELETE /v1/devices/me` means that it already succeeded.
- **401 in any other case:** the server does not know the phone, for example after a restore. A new invite is needed; id and token can stay the same, the shares must be confirmed again.
- **`self` different from the local state:** the local one counts, and the phone repeats `PUT /v1/status`.
- **`notShared`:** the share is not active. The app shows it and does not confirm by itself: it confirms only after scanning a QR code.
- **5xx or no network:** try again, waiting longer each time.

### What the server knows

Random numbers, who shares with whom, the state of pauses, times, the Apple address of each phone, when it was last asked for its location, whether it allows notifications, and boxes it cannot read. It does not keep who asked whom. Names and public keys never reach it.

## 3. QR codes

Phones are paired only by scanning these codes, in person. The apps read them with their own camera and do not register the `porchlight:` scheme in the system: a link received in a message must not be able to start a pairing.

```
porchlight:first?v=1&s=<server>&i=<invite>
porchlight:person?v=1&s=<server>&i=<invite>&d=<id>&k=<key>&p=<system>&n=<name>
```

`first` is for the first phone of a server. `person` is the code of somebody already registered.

| Field | Content |
|---|---|
| `v` | version, 1. It is checked first: a higher version asks to update the app |
| `s` | server: `https://` and the name, with a port if there is one, and nothing else |
| `i` | invite, 64 lowercase hexadecimal digits. In `person` it can be missing: whoever scans must already be registered |
| `d` | id, 32 lowercase hexadecimal digits |
| `k` | public key, base64url without `=`, 43 characters |
| `p` | `ios` or `android`: needed to decide when silence is a problem |
| `n` | name, from 1 to 40 Unicode code points, without spaces at the ends or control characters |

The values are in UTF-8, with percent-encoding of everything except letters, digits and `-._~`. A `+` read literally stays a `+`. An unknown field is ignored, a repeated one is an error.

Reading errors: `notPorchlight` if the text does not begin with `porchlight:`, `newerVersion`, `damaged` in every other case.

**Order of the steps.** A shows their code with an invite. B scans it, registers if new, confirms, then shows theirs. A scans it and confirms: the share becomes active.
