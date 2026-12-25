// Writes the miniatures into the two apps. Usage: node figures/build.mjs
// The base is not here: it is the lamp, and the app draws it with the colours of the theme.
import { mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { DARK, at, figures } from "./figures.mjs";

const out = new URL("../ios/App/Resources/Assets.xcassets/Figures/", import.meta.url);
const android = new URL("../android/app/src/main/res/drawable/", import.meta.url);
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

/** The same drawing for Android, where a path takes nothing from the group around it. */
function vector(figure) {
  const [outline, parts] = svg(figure).match(/<g (?:fill|stroke)=.*?<\/g>/gs);
  const attribute = (text, name) => text.match(new RegExp(` ${name}="([^"]*)"`))?.[1];
  const paths = (group) => {
    const [head] = group.match(/^<g[^>]*>/);
    return group.match(/<path[^>]*>/g).map((path) => {
      const value = (name) => attribute(path, name) ?? attribute(head, name);
      const written = [["pathData", attribute(path, "d")]];
      const paint = (kind, extra) => {
        const color = value(kind);
        if (!color || color === "none") return;
        written.push([`${kind}Color`, color], ...extra);
        const opacity = value(`${kind}-opacity`);
        if (opacity) written.push([`${kind}Alpha`, Number(opacity)]);
      };
      paint("fill", []);
      paint("stroke", [["strokeWidth", Number(value("stroke-width"))], ["strokeLineCap", "round"], ["strokeLineJoin", "round"]]);
      const xml = `<path ${written.map(([name, text]) => `android:${name}="${text}"`).join(" ")}/>`;
      return attribute(path, "transform") ? `<group android:translateX="64" android:scaleX="-1">${xml}</group>` : xml;
    });
  };
  return `<!-- Made by figures/build.mjs -->
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="86dp" android:height="94dp" android:viewportWidth="86" android:viewportHeight="94">
<group android:translateX="11" android:translateY="5">
${[...paths(outline), ...paths(parts)].join("\n")}
</group>
</vector>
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
mkdirSync(android, { recursive: true });
for (const old of readdirSync(android).filter((name) => name.startsWith("figure_"))) rmSync(new URL(old, android));
for (const figure of figures) writeFileSync(new URL(`figure_${figure.id}.xml`, android), vector(figure));
console.log(`${figures.length} figures`);
