/**
 * The rider app's Content Security Policy, from the one API origin it calls.
 * Shared by `vite.config.ts` (meta tag) and the tests.
 *
 * No inline script and no eval; styles and the Pretendard font from this
 * origin and jsDelivr only; network only to this origin, the API and the font
 * CDN; no frames, plugins or foreign form targets.
 */
export function riderCsp(apiBase) {
  const api = new URL(apiBase).origin;
  return [
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self' https://cdn.jsdelivr.net",
    "font-src 'self' https://cdn.jsdelivr.net",
    `connect-src 'self' ${api} https://cdn.jsdelivr.net`,
    "img-src 'self' data:",
    "manifest-src 'self'",
    "worker-src 'self'",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
  ].join("; ");
}
