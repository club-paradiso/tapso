import { test } from "node:test";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { parse } from "postcss";

test("marketing and rider stylesheets parse without discarded rules", () => {
  for (const file of readdirSync("src", { recursive: true, encoding: "utf8" })) {
    if (!file.endsWith(".css")) continue;
    const from = join("src", file);
    parse(readFileSync(from, "utf8"), { from });
  }
});
