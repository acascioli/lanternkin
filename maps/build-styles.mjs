// Writes the three map styles of the app. Usage: npm install && node build-styles.mjs
//
// "{server}" in the addresses is replaced by the app with the server read from
// the QR code. The world is drawn first and coarsely, Italy over it in detail.
import { mkdirSync, writeFileSync } from "node:fs";
import { layers, namedFlavor } from "@protomaps/basemaps";

const out = new URL("../ios/App/Resources/Styles/", import.meta.url);
/** The box that maps/deploy/update-maps.sh cuts out for Italy. */
const ITALY = [6.5, 35.3, 18.7, 47.2];
/** The world has tiles down to this zoom, Italy from the next one. */
const WORLD_ZOOM = 6;

const palettes = {
  "porchlight-light": {
    base: "light",
    land: "#EDF0E6", water: "#A5CDE2", park: "#C9DFB8", wood: "#D3E3C5", block: "#E1E5D8", road: "#FFFFFF", major: "#F6DDA0",
    casing: "#DADFD0", rail: "#C4CABB", border: "#9AA595", place: "#4F5D4C", quiet: "#6C7868", waterText: "#3F6F87", halo: "#F7F9F2",
    house: "#D6DBCC", houseEdge: "#BCC4AF",
  },
  "porchlight-dark": {
    base: "dark",
    land: "#14263C", water: "#0A1728", park: "#173431", wood: "#162F33", block: "#1A2E47", road: "#2C4462", major: "#4B5C74",
    casing: "#14263C", rail: "#2A3D57", border: "#5C7088", place: "#9FB2C4", quiet: "#8297AB", waterText: "#6C8DAA", halo: "#0D1B2E",
    house: "#24405F", houseEdge: "#365678",
  },
  "porchlight-eye": {
    base: "dark",
    land: "#292325", water: "#141B24", park: "#2A2C24", wood: "#2A2B24", block: "#322B2D", road: "#4B4041", major: "#80502F",
    casing: "#292325", rail: "#433839", border: "#7A5A48", place: "#B5A598", quiet: "#A08F83", waterText: "#71879B", halo: "#1B1719",
    house: "#40363A", houseEdge: "#5E4D4A",
  },
};

/** Every colour of the Protomaps flavour, from the few that were approved. */
function flavor(c) {
  const flavor = { ...namedFlavor(c.base) };
  const rules = [
    [/_label_halo$|_halo$/, c.halo],
    [/^(state|country)_label$/, c.quiet],
    [/^city_label$/, c.place],
    [/^(subplace_label|roads_label_)/, c.quiet],
    [/^ocean_label$/, c.waterText],
    [/^address_label$/, c.quiet],
    [/casing/, c.casing],
    [/^(tunnel|bridges)?_?(highway|major)/, c.major],
    [/^(tunnel|bridges)?_?(minor|link|other|pier)/, c.road],
    [/^railway$/, c.rail],
    [/^boundaries$/, c.border],
    [/^(water|ocean)$/, c.water],
    [/^buildings$/, c.block],
    [/^(park|zoo|scrub)/, c.park],
    [/^wood/, c.wood],
  ];
  for (const key of Object.keys(flavor)) {
    if (typeof flavor[key] !== "string" || !flavor[key].startsWith("#")) continue;
    flavor[key] = rules.find(([pattern]) => pattern.test(key))?.[1] ?? c.land;
  }
  flavor.landcover = {
    grassland: c.park, barren: c.land, urban_area: c.land, farmland: c.land, glacier: c.land, scrub: c.park, forest: c.wood,
  };
  delete flavor.pois;
  return flavor;
}

/** These would need the drawings of Protomaps. The app has its own, for the detailed map: see details(). */
const unwanted = /^(pois|roads_oneway|roads_shields|address_label)$/;
const inWorld = /^(background|earth|landcover|water|boundaries|roads_highway|roads_major|water_label_ocean|earth_label|places_)/;

const name = ["coalesce", ["get", "name:it"], ["get", "name:en"], ["get", "name"]];

function clean(layer) {
  if (layer.type !== "symbol") return layer;
  const layout = Object.fromEntries(Object.entries(layer.layout).filter(([key]) => !key.startsWith("icon-")));
  layout["text-field"] = layer.id.startsWith("roads_") ? ["get", "name"] : name;
  return { ...layer, layout };
}

function world(layer) {
  const base = { ...layer, id: `world_${layer.id}` };
  if (layer.type !== "symbol") return [base];
  // Beyond the last zoom of the world, names inside Italy come from the other source.
  const [w, s, e, n] = ITALY;
  const box = { type: "Polygon", coordinates: [[[w, s], [e, s], [e, n], [w, n], [w, s]]] };
  const outside = ["!", ["within", box]];
  return [
    { ...base, maxzoom: WORLD_ZOOM + 1 },
    { ...base, id: `${base.id}_outside`, minzoom: WORLD_ZOOM + 1, filter: layer.filter ? ["all", asExpression(layer.filter), outside] : outside },
  ];
}

/** Old filters cannot be mixed with expressions such as "within". */
function asExpression(filter) {
  const [operator, key, ...values] = filter;
  if (["all", "any"].includes(operator)) return [operator, ...filter.slice(1).map(asExpression)];
  if (operator === "in" && typeof key === "string") return ["in", ["get", key], ["literal", values]];
  if (operator === "!in") return ["!", ["in", ["get", key], ["literal", values]]];
  if (operator === "has" || operator === "!has") return operator === "has" ? filter : ["!", ["has", key]];
  if (typeof key === "string" && ["==", "!=", "<", "<=", ">", ">="].includes(operator)) return [operator, ["get", key], ...values];
  return filter;
}

/** Peaks and trees are drawn by the app, only where the data say there are some. */
function symbols(c) {
  return [
    {
      id: "trees", type: "fill", source: "italy", "source-layer": "landuse", minzoom: 11,
      filter: ["in", ["get", "kind"], ["literal", ["forest", "wood"]]],
      paint: { "fill-pattern": "trees", "fill-opacity": 0.55 },
    },
    {
      id: "peaks", type: "symbol", source: "italy", "source-layer": "pois", minzoom: 9,
      filter: ["==", ["get", "kind"], "peak"],
      layout: {
        "icon-image": "peak", "icon-anchor": "bottom", "text-field": name, "text-font": ["Noto Sans Italic"], "text-size": 11,
        "text-anchor": "top", "text-offset": [0, 0.2], "text-optional": true,
      },
      paint: { "text-color": c.quiet, "text-halo-color": c.halo, "text-halo-width": 1 },
    },
  ];
}

/**
 * Places worth a drawing, and the zoom they begin at. The app opens the map at about 15: most must be there already.
 * The data also have benches, street lamps and rubbish bins.
 */
const places = {
  transport: [13, ["station", "subway_entrance", "tram_stop", "bus_station", "ferry_terminal", "aerodrome", "taxi"]],
  health: [13, ["hospital", "clinic", "pharmacy", "doctors", "dentist", "veterinary"]],
  culture: [13, [
    "museum", "theatre", "cinema", "library", "attraction", "monument", "castle", "archaeological_site", "ruins", "gallery", "arts_centre",
    "place_of_worship", "monastery", "stadium",
  ]],
  services: [14, [
    "townhall", "police", "fire_station", "post_office", "courthouse", "school", "kindergarten", "university", "college", "bank", "atm",
    "fuel", "charging_station", "parking", "toilets", "drinking_water", "hotel", "hostel", "guest_house",
  ]],
  green: [14, ["park", "garden", "playground", "dog_park", "viewpoint", "beach"]],
  food: [15, ["restaurant", "cafe", "bar", "pub", "fast_food", "ice_cream", "food_court"]],
  shops: [15, [
    "supermarket", "convenience", "bakery", "pastry", "butcher", "greengrocer", "deli", "marketplace", "mall", "department_store", "clothes",
    "shoes", "books", "electronics", "hardware", "florist", "hairdresser", "optician", "tobacco", "newsagent", "chemist", "bicycle", "toys",
  ]],
};

/** Hidden until the detailed map is chosen: the app shows every layer whose name begins with "detail_". */
function details(id, c) {
  // The map keeps a drawing under its name, also when the style changes: each style has its own names.
  const drawing = (name) => `${id}/${name}`;
  const layer = (name, rest) => ({ id: `detail_${name}`, type: "symbol", source: "italy", ...rest, layout: { visibility: "none", ...rest.layout } });
  const text = { "text-color": c.quiet, "text-halo-color": c.halo, "text-halo-width": 1.2 };
  const place = (group, minzoom, kinds, image = group) => layer(group, {
    "source-layer": "pois", minzoom,
    filter: ["in", ["get", "kind"], ["literal", kinds]],
    layout: {
      // As it is written on the door.
      "icon-image": drawing(`place_${image}`), "icon-padding": 6, "text-field": ["get", "name"], "text-font": ["Noto Sans Regular"], "text-size": 11,
      "text-anchor": "top", "text-offset": [0, 0.95], "text-max-width": 8, "text-optional": true,
    },
    paint: text,
  });
  return [
    layer("oneway", {
      "source-layer": "roads", minzoom: 15, filter: ["==", ["get", "oneway"], "yes"],
      layout: { "symbol-placement": "line", "symbol-spacing": 140, "icon-image": drawing("one_way"), "icon-padding": 8 },
    }),
    layer("address", {
      "source-layer": "buildings", minzoom: 16, filter: ["==", ["get", "kind"], "address"],
      layout: { "text-field": ["get", "addr_housenumber"], "text-font": ["Noto Sans Regular"], "text-size": 10.5, "text-padding": 4 },
      paint: text,
    }),
    // The later a layer comes, the sooner it finds room.
    ...Object.entries(places).reverse().map(([group, [minzoom, kinds]]) => place(group, minzoom, kinds)),
    place("bus", 15, ["bus_stop"], "transport"),
  ];
}

/** Where few places are known, the houses alone tell the detailed map from the other one. */
function houses(c) {
  return {
    id: "detail_houses", type: "fill", source: "italy", "source-layer": "buildings", minzoom: 13,
    filter: ["in", ["get", "kind"], ["literal", ["building", "building_part"]]],
    layout: { visibility: "none" },
    paint: { "fill-color": c.house, "fill-outline-color": c.houseEdge },
  };
}

function style(id, c) {
  const wanted = (source) => layers(source, flavor(c), { lang: "it" }).filter((layer) => !unwanted.test(layer.id)).map(clean);
  const all = wanted("italy").filter((layer) => layer.type !== "background");
  const coarse = wanted("world").filter((layer) => inWorld.test(layer.id)).flatMap(world);
  const isLabel = (layer) => layer.type === "symbol";
  const [trees, peaks] = id === "porchlight-eye" ? symbols(c) : [];
  const ground = all.filter((layer) => !isLabel(layer));
  // Trees grow under the roads.
  const firstRoad = ground.findIndex((layer) => layer.id.startsWith("roads_"));
  if (trees) ground.splice(firstRoad, 0, trees);

  ground.splice(ground.findIndex((layer) => layer.id === "buildings") + 1, 0, houses(c));

  const tiles = (map) => [`{server}/maps/${map}/{z}/{x}/{y}.mvt`];
  const credit = '<a href="https://www.openstreetmap.org/copyright">© OpenStreetMap</a>';
  return {
    version: 8,
    name: id,
    glyphs: "{server}/maps/fonts/{fontstack}/{range}.pbf",
    sources: {
      world: { type: "vector", tiles: tiles("world"), minzoom: 0, maxzoom: WORLD_ZOOM, attribution: credit },
      italy: { type: "vector", tiles: tiles("italy"), minzoom: WORLD_ZOOM + 1, maxzoom: 15, bounds: ITALY, attribution: credit },
    },
    layers: [
      ...coarse.filter((layer) => !isLabel(layer)), ...ground,
      ...details(id, c), ...(peaks ? [peaks] : []), ...coarse.filter(isLabel), ...all.filter(isLabel),
    ],
  };
}

mkdirSync(out, { recursive: true });
for (const [id, palette] of Object.entries(palettes)) {
  const built = style(id, palette);
  writeFileSync(new URL(`${id}.json`, out), JSON.stringify(built));
  console.log(id, built.layers.length, "layers");
}
