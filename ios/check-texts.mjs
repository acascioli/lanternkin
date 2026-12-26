// Finds the texts of the app that are written in one language only.
// The compiler already checks that say(…) and language(…) have both: this looks for texts outside them.
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const folders = ["App/Sources", "PorchlightKit/Sources"];

/** The same in every language, or never shown. */
const allowed = [
  /^© OpenStreetMap$/, /^Server$/, /^(Lanternkin|Porchlight)$/, /^Italiano$/, /^English$/, /^(AM|PM)$/, /^Not used$/, /^Almendra-Bold$/, /^LOCATION$|^OTHER$/,
  /^shares\//, /^[A-Z]$/, /^(Eye|Ring)$/, /^Bearer /, /^Authorization$/, /^Content-Type$/, /^CFBundle\w+$/, /^CLError /, /^ZoneEventsEnded$/, /^Solo per le prove/,
  /^APNs /, /^Figures\//, /^(Mech|Xeno|Hacker|Vigilante|Ronin)$/, /^[a-z-]+:\/\//, /^(Google Maps|HERE WeGo|Waze)$/, /^(Emma|Leo|Nora|Demo)$/,
];
/** Words on the screen: a capital letter, an accent, two words in a row, a word before a number. */
const looksLikeText = /^\s*\p{Lu}\p{Ll}|[àèéìòù]|\p{L}{2,}[,.:]? \p{L}{2,}|^\p{L}{2,} \d/u;

let failed = false;
const report = (file, line, message, text) => {
  console.log(`${relative(here, file)}:${line}: ${message}: ${text}`);
  failed = true;
};

for (const folder of folders) {
  for (const entry of readdirSync(join(here, folder), { recursive: true })) {
    if (!entry.endsWith(".swift")) continue;
    const file = join(here, folder, entry);
    const literals = scan(readFileSync(file, "utf8"));
    for (const { line, text, call, isRaw } of literals) {
      if (call || isRaw || allowed.some((pattern) => pattern.test(text))) continue;
      // A piece joined to a value is judged without it: "at \(hour)" is judged as "at ", where one word is enough.
      const words = text.replace(/\\\(([^()]|\([^()]*\))*\)/g, "");
      const isJoined = words !== text || /^\s|\s$/.test(text);
      const isText = isJoined ? /\p{L}{2,}/u : looksLikeText;
      if (/^ (km|min|h +min)$/.test(words)) continue;
      if (isText.test(words)) report(file, line, "only one language", text);
    }
    const calls = Map.groupBy(literals.filter((l) => l.call), (l) => l.call);
    for (const pair of calls.values()) {
      if (pair.length === 2 && pair[0].text === pair[1].text) report(file, pair[0].line, "same text twice", pair[0].text);
    }
  }
}
if (!failed) console.log("Every text is in both languages");
process.exit(failed ? 1 : 0);

/** The string literals of a Swift file. `call` is the pair they belong to, if any. */
function scan(code) {
  const found = [];
  const open = [];
  let line = 1;
  for (let i = 0; i < code.length; i++) {
    const c = code[i];
    if (c === "\n") line++;
    else if (code.startsWith("//", i)) i = (code.indexOf("\n", i) + 1 || code.length + 1) - 2;
    else if (c === "(") open.push(/\b(say|language)$/.test(code.slice(Math.max(0, i - 12), i)) ? i : 0);
    else if (c === ")") open.pop();
    else if (c === '"') {
      const isRaw = code[i - 1] === "#";
      const end = isRaw ? code.indexOf('"#', i + 1) : endOfString(code, i + 1);
      found.push({ line, text: code.slice(i + 1, end), call: open.findLast(Boolean), isRaw });
      i = isRaw ? end + 1 : end;
    }
  }
  return found;
}

/** A value inside a string can have strings of its own. */
function endOfString(code, from) {
  for (let i = from; i < code.length; i++) {
    if (code[i] === "\\" && code[i + 1] === "(") {
      let depth = 1;
      for (i += 2; depth > 0; i++) {
        if (code[i] === "(") depth++;
        else if (code[i] === ")") depth--;
        else if (code[i] === '"') i = endOfString(code, i + 1);
      }
      i--;
    } else if (code[i] === "\\") i++;
    else if (code[i] === '"') return i;
  }
  throw new Error("A string does not end");
}
