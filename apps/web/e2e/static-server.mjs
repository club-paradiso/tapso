/**
 * Serves dist/ the way the Vercel project does, for local browser tests:
 * files first, then the `rewrites` and `headers` of apps/web/vercel.json
 * (path patterns `/app/:path*` and `/app/(.*)` only, which is all it uses).
 * Gzip like the CDN, so measured transfer sizes are realistic.
 */
import { createServer } from "node:http";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";
import { gzipSync } from "node:zlib";
import { fileURLToPath } from "node:url";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const dist = join(web, "dist");
const vercel = JSON.parse(readFileSync(join(web, "vercel.json"), "utf8"));

const TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json",
  ".webmanifest": "application/manifest+json",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".webp": "image/webp",
  ".mp4": "video/mp4",
  ".xml": "application/xml",
  ".txt": "text/plain",
};

function toRegex(source) {
  const marked = source.replace(/\(\.\*\)/g, "\u0000").replace(/:\w+\*/g, "\u0000");
  const escaped = marked.replace(/[.+?^${}()|[\]\\*]/g, "\\$&");
  return new RegExp(`^${escaped.replace(/\u0000/g, "(.*)")}$`);
}

function fileFor(pathname) {
  const safe = normalize(decodeURIComponent(pathname)).replace(/^(\.\.[/\\])+/, "");
  const direct = join(dist, safe);
  if (!direct.startsWith(dist)) return null;
  if (existsSync(direct) && statSync(direct).isFile()) return direct;
  const index = join(direct, "index.html");
  if (existsSync(index)) return index;
  return null;
}

export function startStaticServer(port = 4173) {
  const server = createServer((request, response) => {
    const url = new URL(request.url ?? "/", "http://127.0.0.1");
    let file = fileFor(url.pathname);
    if (!file) {
      for (const rule of vercel.rewrites ?? []) {
        if (toRegex(rule.source).test(url.pathname)) {
          file = fileFor(rule.destination);
          break;
        }
      }
    }
    const headers = {};
    for (const rule of vercel.headers ?? []) {
      if (toRegex(rule.source).test(url.pathname)) for (const { key, value } of rule.headers) headers[key] = value;
    }
    if (!file) {
      response.writeHead(404, { "content-type": "text/plain" });
      response.end("not found");
      return;
    }
    let body = readFileSync(file);
    headers["content-type"] = TYPES[extname(file)] ?? "application/octet-stream";
    if (/gzip/.test(request.headers["accept-encoding"] ?? "") && /text|javascript|json|svg|xml|manifest/.test(headers["content-type"])) {
      body = gzipSync(body);
      headers["content-encoding"] = "gzip";
    }
    response.writeHead(200, headers);
    response.end(body);
  });
  return new Promise((resolve) => server.listen(port, "127.0.0.1", () => resolve(server)));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.argv[2] ?? 4173);
  await startStaticServer(port);
  console.log(`static dist on http://127.0.0.1:${port}`);
}
