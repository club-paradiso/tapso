import assert from "node:assert/strict";
import { readdirSync } from "node:fs";
import test from "node:test";

test("the API deploys within the Vercel Hobby function budget", () => {
  const apiFiles = readdirSync(new URL("../api/", import.meta.url), { recursive: true, encoding: "utf8" });
  const functions = apiFiles.filter((file) => /\.[cm]?[jt]sx?$/.test(file));
  assert.ok(functions.length <= 12, `Vercel Hobby allows 12 functions; TAPSO contains ${functions.length}`);
});

test("the consolidated transport preserves public and rewrite paths without routing unknown endpoints", async () => {
  const { GET, POST, OPTIONS } = await import("../api/v1/[publicRoute].ts");
  for (const url of ["https://example.test/v1/catalog", "https://example.test/api/v1/catalog"]) {
    const response = await GET(new Request(url));
    assert.equal(response.status, 200);
    assert.equal(typeof (await response.json()).catalogVersion, "string");
  }
  const timetable = await GET(new Request("https://example.test/api/v1/timetables"));
  assert.equal(timetable.status, 200);
  assert.equal((await timetable.json()).meta.label, "OFFICIAL_DATED");
  const unknown = await GET(new Request("https://example.test/api/v1/synthetic-unknown"));
  assert.equal(unknown.status, 404);
  assert.equal((await unknown.json()).error, "NOT_FOUND");
  const ungrouped = await POST(new Request("https://example.test/api/v1/sessions", {
    method: "POST", headers: { "content-type": "application/json" }, body: "{}",
  }));
  assert.equal(ungrouped.status, 404);
  const preflight = await OPTIONS(new Request("https://example.test/api/v1/feedback", {
    method: "OPTIONS", headers: { origin: "http://localhost:5173", "access-control-request-method": "POST" },
  }));
  assert.ok([204, 403].includes(preflight.status));
});
