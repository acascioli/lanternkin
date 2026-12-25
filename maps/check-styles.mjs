// Checks the styles written by build-styles.mjs.
import { readdirSync, readFileSync } from "node:fs";
import { validateStyleMin } from "@maplibre/maplibre-gl-style-spec";

const folder = new URL("../ios/App/Resources/Styles/", import.meta.url);
const installed = ["Noto Sans Regular", "Noto Sans Medium", "Noto Sans Italic"];
let failed = false;

for (const file of readdirSync(folder)) {
  const text = readFileSync(new URL(file, folder), "utf8");
  const style = JSON.parse(text.replaceAll("{server}", "https://example.org"));
  const fonts = new Set();
  JSON.stringify(style, (key, value) => {
    if (key === "text-font") for (const word of JSON.stringify(value).match(/Noto[^"]*/g)) fonts.add(word);
    return value;
  });
  const problems = [
    ...validateStyleMin(style).map((error) => error.message),
    ...[...fonts].filter((font) => !installed.includes(font)).map((font) => `${font} is not on the server`),
    // Until it is asked for, no detail is shown.
    ...style.layers.filter((l) => l.id.startsWith("detail_") !== (l.layout?.visibility === "none")).map((l) => `${l.id} has the wrong visibility`),
  ];
  console.log(file, style.layers.length, "layers", problems.length ? problems : "ok");
  if (process.argv.includes("-v")) {
    console.log(style.layers.map((layer) => layer.id).join(" "));
    console.log([...new Set(text.match(/#[0-9a-fA-F]{3,8}\b|rgba?\([^)]*\)/g))].join(" "));
  }
  failed ||= problems.length > 0;
}
process.exit(failed ? 1 : 0);
