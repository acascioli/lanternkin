// Writes the miniatures into the iPhone app. Usage: node figures/build.mjs
// The base is not here: it is the lamp, and the app draws it with the colours of the theme.
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { DARK, at, figures } from "./figures.mjs";

const out = new URL("../ios/App/Resources/Assets.xcassets/Figures/", import.meta.url);
const info = { author: "xcode", version: 1 };
const json = (value) => JSON.stringify(value, null, 2) + "\n";

/** The figure with a light outline, to be seen over any map. The ground is at 81 of 94, the middle at 43 of 86. */
function svg({ parts }) {
  const outline = parts.filter((part) => part.d).map((part) =>
    `<path d="${part.d}"${at(part.flip)} ${part.w ? `fill="none" stroke-width="${part.w + 3.4}"` : 'stroke-width="2.8"'}/>`);
  const round = 'stroke-linejoin="round" stroke-linecap="round"';
  return `<svg xmlns="http://www.w3.org/2000/svg" width="86" height="94" viewBox="0 0 86 94"><g transform="translate(11 5)">
<g fill="#F4F7FA" stroke="#F4F7FA" ${round}>${outline.join("")}</g>
<g stroke="${DARK}" stroke-width=".9" ${round}>${parts.map((part) => part.art).join("")}</g>
</g></svg>
`;
}

rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });
writeFileSync(new URL("Contents.json", out), json({ info, properties: { "provides-namespace": true } }));
for (const figure of figures) {
  const folder = new URL(`${figure.id}.imageset/`, out);
  mkdirSync(folder);
  writeFileSync(new URL(`${figure.id}.svg`, folder), svg(figure));
  writeFileSync(new URL("Contents.json", folder), json({
    images: [{ filename: `${figure.id}.svg`, idiom: "universal" }], info,
    properties: { "preserves-vector-representation": true },
  }));
}
console.log(`${figures.length} figures`);
