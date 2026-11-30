/**
 * Writes dist/app/sw.js for this build: the rider entry's own files (from
 * Vite's manifest) as the precache list, and a version derived from them, so
 * every deploy that changes the app ships a new worker and every deploy that
 * does not keeps the old one.
 *
 * Runs after `vite build`. Fails the build when the rider entry is missing.
 */
import { createHash } from "node:crypto";
import { readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const dist = join(root, "dist");

export function riderPrecache(manifest) {
  const entry = Object.entries(manifest).find(([key, chunk]) => key === "app/index.html" || chunk.src === "app/index.html")?.[1];
  if (!entry) throw new Error("build-rider-sw: the app/index.html entry is not in the Vite manifest");
  const files = new Set(["/app/", "/app/index.html", "/app/manifest.webmanifest", "/app/icons/icon-192.png", "/app/icons/icon-512.png", "/app/icons/maskable-512.png", "/app/icons/apple-touch-icon.png", "/favicon.svg"]);
  const visit = (chunk, seen = new Set()) => {
    if (!chunk || seen.has(chunk.file)) return;
    seen.add(chunk.file);
    files.add(`/${chunk.file}`);
    for (const css of chunk.css ?? []) files.add(`/${css}`);
    for (const asset of chunk.assets ?? []) files.add(`/${asset}`);
    for (const name of [...(chunk.imports ?? []), ...(chunk.dynamicImports ?? [])]) visit(manifest[name], seen);
  };
  visit(entry);
  return [...files].sort();
}

export function renderServiceWorker(template, precache, html) {
  const version = createHash("sha256").update(JSON.stringify(precache)).update(html).digest("hex").slice(0, 16);
  return template.replace("__RIDER_VERSION__", version).replace("__RIDER_PRECACHE__", JSON.stringify(precache));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const manifest = JSON.parse(readFileSync(join(dist, ".vite", "manifest.json"), "utf8"));
  const precache = riderPrecache(manifest);
  const html = readFileSync(join(dist, "app", "index.html"), "utf8");
  const template = readFileSync(join(root, "scripts", "rider-sw.template.js"), "utf8");
  writeFileSync(join(dist, "app", "sw.js"), renderServiceWorker(template, precache, html));
  // The build manifest served nothing to riders; it is not deployed.
  rmSync(join(dist, ".vite"), { recursive: true, force: true });
  console.log(`build-rider-sw: ${precache.length} files precached`);
}
