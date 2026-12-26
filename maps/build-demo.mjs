// Writes the piece of map inside the app, for the demonstration: the centre of Rome, without any server.
// Usage: PMTILES=<the pmtiles program, 1.31.2> node build-demo.mjs
//
// The files have the same addresses as on a server, so the styles do not change.
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { gunzipSync } from "node:zlib";

const out = new URL("../ios/App/Resources/Demo/maps/", import.meta.url);
const pmtiles = process.env.PMTILES ?? "pmtiles";
/**
 * Four tiles of level 12, and everything inside them down to level 14: the apps never show what is
 * around, nor ask for more detail. A missing tile would be a hole in the map.
 */
const box = [12.394, 41.838, 12.567, 41.967];
const [first, last] = [12, 14];
/** The same as in deploy/install-maps.sh. */
const fonts = "https://raw.githubusercontent.com/protomaps/basemaps-assets/028c18f713baecad011301ff7a69acc39bcc2ae7/fonts/";
const layers = new Set(["boundaries", "buildings", "earth", "landcover", "landuse", "places", "pois", "roads", "water"]);
/** Names in other languages are most of the weight. */
const isWanted = (key) => !/^(name:(?!it$|en$)|name\d|pgf:|script|wikidata)/.test(key);

// MARK: The format of the tiles (Mapbox Vector Tile 2.1)

function read(bytes) {
  const fields = [];
  let at = 0;
  const varint = () => {
    let [value, scale] = [0, 1];
    for (;;) {
      const byte = bytes[at++];
      value += (byte & 127) * scale;
      if (byte < 128) return value;
      scale *= 128;
    }
  };
  while (at < bytes.length) {
    const tag = varint();
    const [field, wire] = [tag >> 3, tag & 7];
    const start = at;
    if (wire === 0) fields.push({ field, wire, value: varint() });
    else {
      const length = wire === 2 ? varint() : wire === 1 ? 8 : 4;
      const from = wire === 2 ? at : start;
      fields.push({ field, wire, value: bytes.subarray(from, from + length) });
      at = from + length;
    }
  }
  return fields;
}

function varint(value) {
  const bytes = [];
  while (value > 127) {
    bytes.push((value % 128) | 128);
    value = Math.floor(value / 128);
  }
  return Buffer.from([...bytes, value]);
}

function write(fields) {
  return Buffer.concat(fields.flatMap(({ field, wire, value }) => {
    const tag = varint(field * 8 + wire);
    if (wire === 0) return [tag, varint(value)];
    return wire === 2 ? [tag, varint(value.length), value] : [tag, value];
  }));
}

function numbers(bytes) {
  const found = [];
  for (let at = 0; at < bytes.length;) {
    let [value, scale, byte] = [0, 1, 128];
    while (byte > 127) {
      byte = bytes[at++];
      value += (byte & 127) * scale;
      scale *= 128;
    }
    found.push(value);
  }
  return found;
}

const letters = new Set();

function slim(tile) {
  return write(read(tile).flatMap((layer) => {
    const parts = read(layer.value);
    const all = (field) => parts.filter((part) => part.field === field).map((part) => part.value);
    if (!layers.has(all(1)[0].toString())) return [];
    const [keys, values] = [all(3).map(String), all(4)];
    const [newKeys, newValues] = [new Map(), new Map()];
    const place = (map, key) => map.get(key) ?? map.set(key, map.size).get(key);
    const features = all(2).map((feature) => write(read(feature).map((part) => {
      if (part.field !== 2) return part;
      const tags = numbers(part.value);
      const kept = [];
      for (let i = 0; i < tags.length; i += 2) {
        const [key, value] = [keys[tags[i]], values[tags[i + 1]]];
        if (!isWanted(key)) continue;
        if (key.startsWith("name") || key === "addr_housenumber") {
          for (const { field, value: text } of read(value)) if (field === 1) for (const letter of text.toString()) letters.add(letter.codePointAt(0));
        }
        kept.push(varint(place(newKeys, key)), varint(place(newValues, value.toString("latin1"))));
      }
      return { ...part, value: Buffer.concat(kept) };
    })));
    const rest = parts.filter((part) => ![2, 3, 4].includes(part.field));
    const text = (field, value) => ({ field, wire: 2, value });
    return [{
      ...layer,
      value: write([
        ...rest, ...features.map((value) => text(2, value)), ...[...newKeys.keys()].map((key) => text(3, Buffer.from(key))),
        ...[...newValues.keys()].map((value) => text(4, Buffer.from(value, "latin1"))),
      ]),
    }];
  }));
}

// MARK: The work

function tilesOf([west, south, east, north], zoom) {
  const size = 2 ** zoom;
  const column = (lon) => Math.floor(((lon + 180) / 360) * size);
  const row = (lat) => Math.floor(((1 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / Math.PI) / 2) * size);
  const found = [];
  for (let x = column(west); x <= column(east); x++) for (let y = row(north); y <= row(south); y++) found.push([zoom, x, y]);
  return found;
}

const builds = await (await fetch("https://build-metadata.protomaps.dev/builds.json")).json();
const build = builds.at(-1);
if (!build.version.startsWith("4.")) throw new Error(`build ${build.key} has version ${build.version}: the styles need 4`);

const folder = mkdtempSync(`${tmpdir()}/demo-map-`);
rmSync(out, { recursive: true, force: true });
let [count, weight] = [0, 0];
const save = (path, data) => {
  const file = new URL(path, out);
  mkdirSync(new URL(".", file), { recursive: true });
  writeFileSync(file, data);
  weight += data.length;
};

const file = `${folder}/demo.pmtiles`;
execFileSync(pmtiles, [
  "extract", "--quiet", `https://build.protomaps.com/${build.key}`, file, `--bbox=${box}`, `--minzoom=${first}`, `--maxzoom=${last}`,
], { stdio: "inherit" });
for (let zoom = first; zoom <= last; zoom++) {
  for (const [z, x, y] of tilesOf(box, zoom)) {
    const raw = execFileSync(pmtiles, ["tile", file, z, x, y].map(String), { maxBuffer: 2 ** 26 });
    if (raw.length === 0) throw new Error(`tile ${z}/${x}/${y} is missing`);
    save(`italy/${z}/${x}/${y}.mvt`, slim(raw[0] === 0x1f ? gunzipSync(raw) : raw));
    count++;
  }
}
rmSync(folder, { recursive: true });

const ranges = [...new Set([0, ...[...letters].map((letter) => Math.floor(letter / 256))])].sort((a, b) => a - b);
for (const font of ["Noto Sans Regular", "Noto Sans Medium", "Noto Sans Italic"]) {
  for (const range of ranges) {
    const name = `${font}/${range * 256}-${range * 256 + 255}.pbf`;
    const answer = await fetch(fonts + encodeURI(name));
    if (!answer.ok) throw new Error(`${name}: ${answer.status}`);
    save(encodeURI(`fonts/${name}`), Buffer.from(await answer.arrayBuffer()));
  }
}
console.log(`${build.key}: ${count} tiles, letters ${ranges.map((range) => range * 256)}, ${(weight / 1e6).toFixed(1)} MB`);
