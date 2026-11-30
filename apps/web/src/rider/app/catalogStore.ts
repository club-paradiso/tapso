/**
 * The catalog on this device: the last good copy from Cache Storage first, so
 * search works offline and on a slow connection, then the network copy when
 * it differs. A copy that does not validate is never used, and the cached one
 * stays (`JejuTransitCatalog.decode` rule).
 */

import { decodeCatalog, DestinationSearchIndex, type TransitCatalog } from "../core/catalog.ts";
import { TransitFailure, type TransitApiClient } from "../core/api.ts";

export const DATA_CACHE = "tapso-rider-data-v1";

export type CatalogStatus = "loading" | "ready" | "failed";

export interface CatalogState {
  status: CatalogStatus;
  catalog: TransitCatalog | null;
  index: DestinationSearchIndex | null;
  /** Where the copy in use came from. */
  source: "network" | "device" | null;
  /** The last network attempt failed while a device copy is in use. */
  refreshFailed: boolean;
  error: TransitFailure | null;
}

type Listener = (state: CatalogState) => void;

export class CatalogStore {
  private state: CatalogState = { status: "loading", catalog: null, index: null, source: null, refreshFailed: false, error: null };
  private readonly listeners = new Set<Listener>();
  private readonly api: Pick<TransitApiClient, "catalog" | "baseUrl">;
  private loading: Promise<void> | null = null;
  private routeStopsCache = new Map<string, Array<{ sequence: number; name: string }>>();

  constructor(api: Pick<TransitApiClient, "catalog" | "baseUrl">) {
    this.api = api;
  }

  get snapshot(): CatalogState {
    return this.state;
  }

  subscribe(listener: Listener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private set(patch: Partial<CatalogState>): void {
    this.state = { ...this.state, ...patch };
    for (const listener of this.listeners) listener(this.state);
  }

  private use(catalog: TransitCatalog, source: "network" | "device"): void {
    this.routeStopsCache.clear();
    this.set({ status: "ready", catalog, index: new DestinationSearchIndex(catalog), source, error: null });
  }

  /** Stops of a variant by sequence, for checking remembered journeys. */
  stopsOf = (routeId: string): Array<{ sequence: number; name: string }> | null => {
    const index = this.state.index;
    if (!index) return null;
    const cached = this.routeStopsCache.get(routeId);
    if (cached) return cached;
    const route = index.routeById(routeId);
    if (!route) return null;
    const stops = index.routeStops(route).map(({ sequence, name }) => ({ sequence, name }));
    this.routeStopsCache.set(routeId, stops);
    return stops;
  };

  load(): Promise<void> {
    this.loading ??= this.run().finally(() => {
      this.loading = null;
    });
    return this.loading;
  }

  private cacheKey(): string {
    return `${this.api.baseUrl}/v1/catalog`;
  }

  private async run(): Promise<void> {
    if (!this.state.catalog) {
      const device = await this.readDevice();
      if (device) this.use(device, "device");
    }
    try {
      const body = await this.api.catalog();
      const catalog = decodeCatalog(body);
      if (catalog.catalogVersion !== this.state.catalog?.catalogVersion) {
        this.use(catalog, "network");
        await this.writeDevice(catalog);
      } else {
        this.set({ source: "network", refreshFailed: false });
      }
      this.set({ refreshFailed: false });
    } catch (error) {
      const failure = error instanceof TransitFailure ? error : new TransitFailure("unexpectedResponse");
      if (this.state.catalog) this.set({ refreshFailed: true, error: failure });
      else this.set({ status: "failed", error: failure });
    }
  }

  private async readDevice(): Promise<TransitCatalog | null> {
    try {
      if (typeof caches === "undefined") return null;
      const cache = await caches.open(DATA_CACHE);
      const response = await cache.match(this.cacheKey());
      if (!response) return null;
      return decodeCatalog(await response.json());
    } catch {
      return null;
    }
  }

  private async writeDevice(catalog: TransitCatalog): Promise<void> {
    try {
      if (typeof caches === "undefined") return;
      const cache = await caches.open(DATA_CACHE);
      await cache.put(this.cacheKey(), new Response(JSON.stringify(catalog), { headers: { "content-type": "application/json" } }));
    } catch {
      // Storage full or blocked: the copy in memory still serves this visit.
    }
  }
}
