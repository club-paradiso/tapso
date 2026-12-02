/**
 * Public transit endpoints that share one Vercel function to fit the Hobby
 * function budget. Select only the routes this function replaces. Each former
 * entry point keeps its own bounded runtime state within this process.
 */
import { normalizePath, type TransitApiHandler } from "../../src/apiRouter.ts";
import { createTransitApi, handleTransitRequest } from "../../src/apiRuntime.ts";

const publicPaths = new Set([
  "/v1/arrivals", "/v1/catalog", "/v1/cities", "/v1/feedback", "/v1/matches", "/v1/night-guard",
  "/v1/operating-status", "/v1/route-info", "/v1/routes", "/v1/stops",
  "/v1/timetables", "/v1/vehicles",
]);
const handlers = new Map<string, TransitApiHandler>();

function forward(request: Request): Promise<Response> {
  const url = new URL(request.url);
  const path = normalizePath(url.pathname);
  if (!publicPaths.has(path)) {
    // A filesystem route match alone does not authorize a router endpoint.
    return handleTransitRequest(new Request(new URL("/api/not-found", url), {
      method: request.method, headers: request.headers,
    }));
  }
  let handler = handlers.get(path);
  if (!handler) {
    handler = createTransitApi().handler;
    handlers.set(path, handler);
  }
  return handler(request);
}

export const GET = forward;
export const POST = forward;
export const OPTIONS = forward;
