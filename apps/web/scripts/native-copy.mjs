/**
 * Extracts the rider copy the web shares with the iPhone app, so both say the
 * same words in the same four languages (ko, en, ja, zh-Hans).
 *
 *   node scripts/native-copy.mjs          writes src/rider/generated/*.json
 *   node scripts/native-copy.mjs --check  fails if the committed files drifted
 *
 * Sources (read only): apps/ios/Resources/<lang>.lproj/Localizable.strings and
 * packages/transit-core/Sources/TapsoTransit/TouristStopGuides.swift. Only the
 * key families the web renders are copied; nothing is translated here.
 */
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const web = join(here, "..");
const repo = join(web, "..", "..");
const out = join(web, "src", "rider", "generated");

export const LANGUAGES = ["ko", "en", "ja", "zh-Hans"];

/** Key families the rider web renders. A prefix ends with "."; anything else is an exact key. */
export const SHARED_KEYS = [
  "ride.",
  "trust.",
  "count.",
  "check.",
  "live.error.",
  "live.stops.",
  "live.route.",
  "live.savedChanged.",
  "live.ride.ended.",
  "route.",
  "nightGuard.",
  "search.catalog.",
  "boarding.",
  "end.",
  "common.",
  "home.lastBus.",
  "home.place.",
  "home.question",
  "home.recentDestinations",
  "home.rideAgain",
  "home.privacy",
];

function wanted(key) {
  return SHARED_KEYS.some((entry) => (entry.endsWith(".") ? key.startsWith(entry) : key === entry));
}

/** `"key" = "value";` with \" \\ \n escapes, one per line, comments skipped. */
export function parseStrings(text) {
  const entries = {};
  const pattern = /^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;\s*$/gm;
  for (const match of text.matchAll(pattern)) {
    const unescape = (value) => value.replace(/\\(["\\n])/g, (_, char) => (char === "n" ? "\n" : char));
    entries[unescape(match[1])] = unescape(match[2]);
  }
  return entries;
}

export function sharedCopy() {
  const copy = {};
  for (const language of LANGUAGES) {
    const all = parseStrings(readFileSync(join(repo, "apps", "ios", "Resources", `${language}.lproj`, "Localizable.strings"), "utf8"));
    copy[language] = Object.fromEntries(Object.entries(all).filter(([key]) => wanted(key)).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)));
  }
  return copy;
}

export function touristGuides() {
  const source = readFileSync(join(repo, "packages", "transit-core", "Sources", "TapsoTransit", "TouristStopGuides.swift"), "utf8");
  const fields = ["stopId", "stopNameKo", "spotNameKo", "spotNameEn", "spotNameZh", "spotNameJa", "blurbEn", "blurbZh", "blurbJa"];
  const guides = [];
  for (const block of source.matchAll(/TouristStopGuide\(\s*\n([\s\S]*?)\n\s*\)/g)) {
    const guide = {};
    for (const field of fields) {
      const match = new RegExp(`${field}:\\s*"((?:[^"\\\\]|\\\\.)*)"`).exec(block[1]);
      if (!match) throw new Error(`TouristStopGuides.swift: ${field} missing in a guide`);
      guide[field] = match[1].replace(/\\(["\\])/g, "$1");
    }
    const extra = source.split("\n").find(line => line.trim().startsWith('"'+guide.stopId+'": ['));
    guide.poleIDs = extra?.match(/JEB\d+/g) ?? [guide.stopId];
    guides.push(guide);
  }
  if (guides.length < 20) throw new Error(`TouristStopGuides.swift: only ${guides.length} guides parsed`);
  return guides;
}

export function rendered() {
  const files = {};
  const copy = sharedCopy();
  for (const language of LANGUAGES) files[`native-copy.${language}.json`] = `${JSON.stringify(copy[language], null, 1)}\n`;
  files["tourist-guides.json"] = `${JSON.stringify(touristGuides(), null, 1)}\n`;
  return files;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const files = rendered();
  if (process.argv.includes("--check")) {
    const drifted = Object.entries(files).filter(([name, text]) => {
      try {
        return readFileSync(join(out, name), "utf8") !== text;
      } catch {
        return true;
      }
    });
    if (drifted.length > 0) {
      console.error(`native copy drifted: ${drifted.map(([name]) => name).join(", ")}. Run: node scripts/native-copy.mjs`);
      process.exit(1);
    }
    console.log(`native copy matches (${Object.keys(files).length} files)`);
  } else {
    mkdirSync(out, { recursive: true });
    for (const [name, text] of Object.entries(files)) writeFileSync(join(out, name), text);
    console.log(`wrote ${Object.keys(files).length} files to ${out}`);
  }
}
