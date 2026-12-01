/**
 * Paths of the rider app, all under `/app/`. A path carries only public
 * route-network facts (a place name, a route ID, stop sequences): never a
 * session id or a credential. A reload lands on the same screen.
 */

export const APP_BASE = "/app";

export type Screen =
  | { name: "home" }
  | { name: "search"; query: string; mode: "place" | "number" }
  | { name: "place"; place: string }
  | { name: "board"; routeId: string; destination: number; boarding: number | null }
  | { name: "route"; routeNo: string; routeId: string | null }
  | { name: "ride" }
  | { name: "settings" }
  | { name: "notFound" };

export function parse(pathname: string, search: string): Screen {
  if (!pathname.startsWith(APP_BASE)) return { name: "notFound" };
  const rest = pathname.slice(APP_BASE.length).replace(/\/+$/, "");
  const params = new URLSearchParams(search);
  const parts = rest.split("/").filter(Boolean).map((part) => {
    try {
      return decodeURIComponent(part);
    } catch {
      return part;
    }
  });
  if (parts.length === 0) return { name: "home" };
  switch (parts[0]) {
    case "search":
      return { name: "search", query: params.get("q") ?? "", mode: params.get("by") === "number" ? "number" : "place" };
    case "to":
      return parts[1] ? { name: "place", place: parts[1] } : { name: "notFound" };
    case "board": {
      const destination = Number(parts[2]);
      return parts[1] && /^[A-Za-z0-9_-]{1,64}$/.test(parts[1]) && Number.isInteger(destination) && destination > 0
        ? { name: "board", routeId: parts[1], destination, boarding: positive(params.get("from")) }
        : { name: "notFound" };
    }
    case "route":
      return parts[1] && /^[0-9A-Za-z가-힣-]{1,16}$/.test(parts[1])
        ? { name: "route", routeNo: parts[1], routeId: parts[2] && /^[A-Za-z0-9_-]{1,64}$/.test(parts[2]) ? parts[2] : null }
        : { name: "notFound" };
    case "ride":
      return { name: "ride" };
    case "settings":
      return { name: "settings" };
    default:
      return { name: "notFound" };
  }
}

function positive(value: string | null): number | null {
  const number = Number(value);
  return value !== null && Number.isInteger(number) && number > 0 ? number : null;
}

export function href(screen: Screen): string {
  switch (screen.name) {
    case "home": return `${APP_BASE}/`;
    case "search": {
      const params = new URLSearchParams();
      if (screen.query) params.set("q", screen.query);
      if (screen.mode === "number") params.set("by", "number");
      const query = params.toString();
      return `${APP_BASE}/search${query ? `?${query}` : ""}`;
    }
    case "place": return `${APP_BASE}/to/${encodeURIComponent(screen.place)}`;
    case "board": return `${APP_BASE}/board/${encodeURIComponent(screen.routeId)}/${screen.destination}${screen.boarding ? `?from=${screen.boarding}` : ""}`;
    case "route": return `${APP_BASE}/route/${encodeURIComponent(screen.routeNo)}${screen.routeId ? `/${encodeURIComponent(screen.routeId)}` : ""}`;
    case "ride": return `${APP_BASE}/ride`;
    case "settings": return `${APP_BASE}/settings`;
    case "notFound": return `${APP_BASE}/`;
  }
}
