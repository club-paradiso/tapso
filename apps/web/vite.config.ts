import { defineConfig, loadEnv, type Plugin } from "vite";
import react from "@vitejs/plugin-react";
import { fileURLToPath } from "node:url";
import { riderCsp } from "./scripts/rider-csp.mjs";

/** The API the rider app may call. Overridable for local synthetic runs; never a secret. */
const DEFAULT_API_BASE = "https://tapso-api.vercel.app";

/**
 * The rider app's Content Security Policy, applied as a meta tag in production
 * builds only (the dev server injects inline scripts for hot reload).
 * `frame-ancestors` cannot live in a meta tag, so `vercel.json` sends it as a
 * header. The marketing page is untouched.
 */
function riderHtml(apiBase: string): Plugin {
  return {
    name: "tapso-rider-html",
    apply: "build",
    transformIndexHtml: {
      order: "post",
      handler(html, context) {
        if (!context.path.startsWith("/app/")) return html;
        const api = new URL(apiBase).origin;
        return html
          .replace("<!--rider-csp-->", `<meta http-equiv="Content-Security-Policy" content="${riderCsp(apiBase)}" />`)
          // The API is another origin: open its connection while the app script loads.
          .replace("</head>", `    <link rel="preconnect" href="${api}" crossorigin />\n  </head>`);
      },
    },
  };
}

export default defineConfig(({ mode, isSsrBuild }) => {
  const env = loadEnv(mode, process.cwd(), "VITE_");
  const apiBase = env.VITE_TAPSO_API_BASE || DEFAULT_API_BASE;
  return {
    plugins: [react(), riderHtml(apiBase)],
    define: {
      __TAPSO_API_BASE__: JSON.stringify(apiBase),
      __TAPSO_RIDER_BUILD__: JSON.stringify(process.env.VERCEL_GIT_COMMIT_SHA?.slice(0, 12) || "local"),
    },
    build: isSsrBuild
      ? {}
      : {
          // The marketing page and the rider app are two entries of one deployment.
          manifest: true,
          rollupOptions: {
            input: {
              main: fileURLToPath(new URL("./index.html", import.meta.url)),
              app: fileURLToPath(new URL("./app/index.html", import.meta.url)),
            },
          },
        },
  };
});
