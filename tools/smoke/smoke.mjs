// Checks a running server with two made-up phones, which are deleted at the end.
// Usage: node smoke.mjs <base url> < invite-code
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";

const base = process.argv[2];
const invite = readFileSync(0, "utf8").split("\n")[0].trim();
const vectors = JSON.parse(readFileSync(new URL("../../protocol/vectors.json", import.meta.url), "utf8"));
const box = Buffer.from(vectors.valid[0].box, "hex").toString("base64");

async function call(phone, method, path, body) {
  const response = await fetch(base + path, {
    method,
    headers: phone ? { Authorization: `Bearer ${phone.token}` } : {},
    body: body && JSON.stringify(body),
    signal: AbortSignal.timeout(15_000),
  });
  const text = await response.text();
  return { status: response.status, body: text && response.headers.get("content-type") === "application/json" ? JSON.parse(text) : text };
}

async function expect(status, ...request) {
  const answer = await call(...request);
  assert.equal(answer.status, status, `${request[1]} ${request[2]}: ${JSON.stringify(answer)}`);
  return answer.body;
}

async function register(code) {
  const phone = { id: randomBytes(16).toString("hex"), token: randomBytes(32).toString("hex") };
  await expect(201, null, "POST", "/v1/devices", { invite: code, ...phone });
  return phone;
}

let order = 0;
const peers = async (phone) => (await expect(200, phone, "GET", "/v1/positions")).peers;
const send = (from, to) => ["PUT", "/v1/positions", { order: ++order, positions: [{ to: to.id, box }] }];

const phones = [];
try {
  const a = await register(invite);
  phones.push(a);
  const b = await register((await expect(201, a, "POST", "/v1/invites")).invite);
  phones.push(b);
  await expect(403, null, "POST", "/v1/devices", { invite, id: randomBytes(16).toString("hex"), token: randomBytes(32).toString("hex") });

  await expect(200, a, "POST", `/v1/shares/${b.id}/confirm`);
  assert.deepEqual((await expect(200, a, ...send(a, b))).notShared, [b.id]);
  assert.equal((await expect(200, b, "POST", `/v1/shares/${a.id}/confirm`)).active, true);

  await expect(200, a, ...send(a, b));
  assert.equal((await peers(b))[0].box, box);
  await expect(204, a, "PUT", "/v1/status", { order: ++order, state: "paused" });
  assert.equal((await peers(b))[0].box, undefined);
  await expect(409, a, ...send(a, b));
  assert.equal((await expect(409, a, "PUT", "/v1/status", { order: 1, state: "active" })).error, "out_of_order");
  await expect(204, a, "PUT", "/v1/status", { order: ++order, state: "active" });
  await expect(200, a, ...send(a, b));
  await expect(204, b, "DELETE", `/v1/shares/${a.id}`);
  assert.deepEqual(await peers(a), []);
  assert.deepEqual(await peers(b), []);
  await expect(401, null, "GET", "/v1/positions");
  await expect(404, null, "GET", "/");
  console.log("ok: registration, sharing, position, pause and revocation");
} finally {
  for (const phone of phones) await call(phone, "DELETE", "/v1/devices/me");
}
