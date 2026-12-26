/**
 * The web rider's ride lifecycle: create, read, confirm, end.
 *
 * Rules carried over from the native client and the API contract:
 * - Creation is `idempotent-v1`. An ambiguous outcome (no answer, 5xx) is
 *   replayed with the same secret and key, so a double tap, a timeout or a
 *   reload never opens two rides. A definitive refusal is never retried.
 * - Confirmation is not blindly retried. After an ambiguous outcome the
 *   session is read again and whatever the server holds is shown.
 * - Polling follows `LivePollingPolicy` and only runs while the page is
 *   visible: a hidden tab is not guiding anyone, and browsers throttle or
 *   freeze it anyway. Out-of-order answers are dropped.
 * - 401, 404 and 410 end the ride locally and delete its bearer.
 * - Nothing here relies on `unload`: the server's own expiry is the fallback
 *   for a ride the rider never ended.
 */

import { TransitFailure, type JourneySessionView, type SessionCreateInput, type TransitApiClient } from "./api.ts";
import { guidanceForRide, pollInterval, rideSignal, type RideGuidance } from "./guidance.ts";
import { attemptFor, clearPendingAttempt, isReplayable } from "./sessionAuth.ts";
import { clearActiveRide, loadActiveRide, rememberJourney, saveActiveRide, type ActiveRide, type JourneyPlan } from "./rideStore.ts";
import type { KeyValueStore } from "./storage.ts";

export type ControllerPhase = "idle" | "creating" | "active" | "ending" | "ended";

export interface ControllerState {
  phase: ControllerPhase;
  ride: ActiveRide | null;
  view: JourneySessionView | null;
  /** When `view` was received by this browser (ms). Not a provider observation time. */
  viewAt: number | null;
  isOffline: boolean;
  /** The last read or mutation failure, while the ride goes on. */
  lastError: TransitFailure | null;
  /** Why the ride or its creation stopped for good. */
  fatal: TransitFailure | null;
  /** True while a create is being replayed after an ambiguous answer. */
  creationReplaying: boolean;
  reading: boolean;
  confirming: boolean;
  restored: boolean;
  /** Cached positions are last-known until a foreground response arrives. */
  needsRead: boolean;
}

export interface ControllerDeps {
  api: Pick<TransitApiClient, "createSession" | "readSession" | "confirmVehicle" | "endSession">;
  store: KeyValueStore;
  now?: () => number;
  setTimer?: (fn: () => void, ms: number) => unknown;
  clearTimer?: (handle: unknown) => void;
  /** Waits between creation replays; tests pass a no-op. */
  sleep?: (ms: number) => Promise<void>;
  isVisible?: () => boolean;
  isOnline?: () => boolean;
}

const DEFINITIVE_END = new Set(["sessionNotFound", "sessionExpired", "unauthorized"]);
const CREATE_REPLAYS = 3;

export class RideController {
  private state: ControllerState;
  private readonly listeners = new Set<(state: ControllerState) => void>();
  private readonly deps: Required<ControllerDeps>;
  private timer: unknown = null;
  private generation = 0;
  private retryAt = 0;
  private reading: Promise<void> | null = null;
  private recoveryStartedAt: number | null = null;
  private inflight: AbortController | null = null;
  private createPromise: Promise<ActiveRide | null> | null = null;

  constructor(deps: ControllerDeps) {
    this.deps = {
      now: () => Date.now(),
      setTimer: (fn, ms) => setTimeout(fn, ms),
      clearTimer: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
      sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
      isVisible: () => (typeof document === "undefined" ? true : document.visibilityState === "visible"),
      isOnline: () => (typeof navigator === "undefined" ? true : navigator.onLine !== false),
      ...deps,
    };
    const ride = loadActiveRide(this.deps.store, this.deps.now());
    this.state = {
      phase: ride ? "active" : "idle",
      ride,
      view: ride?.lastView ?? null,
      viewAt: ride?.lastViewAt ?? null,
      isOffline: !this.deps.isOnline(),
      lastError: null,
      fatal: null,
      creationReplaying: false,
      reading: false,
      confirming: false,
      restored: ride !== null,
      needsRead: ride !== null,
    };
  }

  get snapshot(): ControllerState {
    return this.state;
  }

  subscribe(listener: (state: ControllerState) => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private set(patch: Partial<ControllerState>): void {
    this.state = { ...this.state, ...patch };
    for (const listener of this.listeners) listener(this.state);
  }

  /** The guidance for the current view, or `null` before a bus is confirmed. */
  guidance(state = this.state): RideGuidance | null {
    const { view, ride, isOffline } = state;
    if (!view || !ride || !view.selectedVehicleId) return null;
    const signal = rideSignal(view, isOffline);
    if (state.needsRead || state.lastError) signal.freshness = "stale";
    return guidanceForRide(signal, ride.plan.destination.sequence - ride.plan.boarding.sequence);
  }

  /* -------------------------------------------------------------- creation */

  /**
   * Opens a ride for `plan`. Concurrent calls share one attempt; a ride that
   * is already open is returned as it is, never replaced.
   */
  start(plan: JourneyPlan, options: { riderState?: SessionCreateInput["riderState"]; language?: SessionCreateInput["language"] } = {}): Promise<ActiveRide | null> {
    if (this.state.ride) return Promise.resolve(this.state.ride);
    if (this.createPromise) return this.createPromise;
    this.createPromise = this.create(plan, options).finally(() => {
      this.createPromise = null;
    });
    return this.createPromise;
  }

  private async create(plan: JourneyPlan, options: { riderState?: SessionCreateInput["riderState"]; language?: SessionCreateInput["language"] }): Promise<ActiveRide | null> {
    const generation = this.generation;
    const input: SessionCreateInput = {
      routeId: plan.routeId,
      cityCode: plan.cityCode,
      boardingStopSequence: plan.boarding.sequence,
      destinationStopSequence: plan.destination.sequence,
      ...(options.riderState ? { riderState: options.riderState } : {}),
      ...(options.language ? { language: options.language } : {}),
    };
    const attempt = attemptFor(this.deps.store, input, this.deps.now());
    this.set({ phase: "creating", fatal: null, lastError: null, creationReplaying: false, restored: false });

    for (let replay = 0; ; replay += 1) {
      if (generation !== this.generation) return null;
      try {
        const { session } = await this.deps.api.createSession(input, { secret: attempt.secret, key: attempt.key });
        if (generation !== this.generation) return null;
        if (this.adoptReplacement()) return null;
        const token = session.sessionToken;
        if (!token || !/^[0-9a-f]{64}$/.test(token) || !/^r2_[A-Za-z0-9_-]{43}$/.test(session.id)) {
          throw new TransitFailure("unexpectedResponse", 201);
        }
        const { sessionToken: _secret, ...view } = session;
        const now = this.deps.now();
        const ride: ActiveRide = {
          v: 1,
          sessionId: session.id,
          token,
          plan,
          createdAt: now,
          expiresAt: Date.parse(session.expiresAt) || now + 4 * 60 * 60 * 1_000,
          lastView: view,
          lastViewAt: now,
          rejected: [],
        };
        saveActiveRide(this.deps.store, ride);
        clearPendingAttempt(this.deps.store);
        rememberJourney(this.deps.store, plan, now);
        this.set({ phase: "active", ride, view, viewAt: now, creationReplaying: false, lastError: null, needsRead: !this.deps.isVisible() });
        this.schedule(0);
        return ride;
      } catch (error) {
        const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
        if (generation !== this.generation) return null;
        const canReplay = failure.isAmbiguous && failure.isTransient && replay < CREATE_REPLAYS && isReplayable(attempt, this.deps.now());
        if (!canReplay) {
          // A definitive refusal will be refused again: start the next try fresh.
          if (!failure.isAmbiguous || failure.failure === "conflict") clearPendingAttempt(this.deps.store);
          this.set({ phase: "idle", fatal: failure, creationReplaying: false });
          return null;
        }
        this.set({ creationReplaying: true, lastError: failure });
        await this.deps.sleep(1_000 * 2 ** replay);
      }
    }
  }

  /* ----------------------------------------------------------------- reads */

  /** Resume, reconnect and manual refresh share the same in-flight GET. */
  async refresh(): Promise<void> {
    const ride = this.state.ride;
    if (!ride || this.state.phase !== "active" || !this.deps.isVisible()) return;
    if (this.reading) return this.reading;
    const wait = this.retryAt - this.deps.now();
    if (wait > 0) {
      this.schedule(wait);
      return;
    }
    this.cancelTimer();
    const controller = new AbortController();
    this.inflight = controller;
    this.reading = this.read(ride, controller);
    this.set({ reading: true });
    return this.reading;
  }

  private async read(ride: ActiveRide, controller: AbortController): Promise<void> {
    try {
      // Include synchronous transport failures in the same cleanup path.
      await Promise.resolve();
      if (controller.signal.aborted) return;
      const view = await this.deps.api.readSession(ride.sessionId, ride.token, controller.signal);
      if (controller.signal.aborted || this.state.ride?.sessionId !== ride.sessionId) return;
      this.apply(view);
    } catch (error) {
      if (!controller.signal.aborted) this.onFailure(error);
    } finally {
      if (this.inflight === controller) {
        this.inflight = null;
        this.reading = null;
        this.set({ reading: false });
        if (this.state.phase === "active") this.scheduleNext();
      }
    }
  }

  private cancelRead(): void {
    this.inflight?.abort();
    this.inflight = null;
    this.reading = null;
  }

  /** A storage event can arrive after a network completion. No store is also valid in private mode. */
  private adoptReplacement(): boolean {
    const other = loadActiveRide(this.deps.store, this.deps.now());
    if (!other || other.sessionId === this.state.ride?.sessionId) return false;
    this.syncFromStore();
    return true;
  }

  private apply(view: JourneySessionView): void {
    if (this.adoptReplacement()) return;
    const ride = this.state.ride!;
    if (view.id !== ride.sessionId) throw new TransitFailure("unexpectedResponse");
    const now = this.deps.now();
    const { sessionToken: _ignored, ...clean } = view;
    const updated: ActiveRide = { ...ride, lastView: clean, lastViewAt: now, expiresAt: Date.parse(view.expiresAt) || ride.expiresAt };
    saveActiveRide(this.deps.store, updated);
    this.set({ ride: updated, view: clean, viewAt: now, lastError: null, isOffline: false, needsRead: !this.deps.isVisible() });
  }

  private onFailure(error: unknown): void {
    const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
    if (DEFINITIVE_END.has(failure.failure)) {
      this.finish(failure);
      return;
    }
    if (failure.retryAfterSeconds) this.retryAt = this.deps.now() + failure.retryAfterSeconds * 1_000;
    this.set({ lastError: failure, isOffline: failure.failure === "offline" });
  }

  private scheduleNext(): void {
    const guidance = this.guidance();
    const now = this.deps.now();
    const trust = this.state.lastError ? "rechecking" : guidance?.trust ?? "rechecking";
    if (trust === "rechecking") this.recoveryStartedAt ??= now;
    else this.recoveryStartedAt = null;
    const remaining = this.state.view?.progress?.remainingStops ?? -1;
    const delay = pollInterval(trust, remaining, this.recoveryStartedAt === null ? null : now - this.recoveryStartedAt);
    this.schedule(Math.max(delay, this.retryAt - now));
  }

  private schedule(ms: number): void {
    this.cancelTimer();
    if (this.state.phase !== "active") return;
    this.timer = this.deps.setTimer(() => {
      this.timer = null;
      // A hidden page waits for `setVisible(true)`; it does not poll.
      if (this.deps.isVisible()) void this.refresh();
    }, ms);
  }

  private cancelTimer(): void {
    if (this.timer !== null) {
      this.deps.clearTimer(this.timer);
      this.timer = null;
    }
  }

  /** Page visibility changed. Coming back reads at once. */
  setVisible(visible: boolean): void {
    if (visible && this.state.phase === "active" && !this.state.reading) void this.refresh();
    if (!visible) {
      this.cancelTimer();
      this.cancelRead();
      this.set({ needsRead: true, reading: false });
    }
  }

  setOnline(online: boolean): void {
    this.set({ isOffline: !online, needsRead: this.state.needsRead || !online });
    if (online && this.state.phase === "active" && this.deps.isVisible()) void this.refresh();
  }

  /** Another tab changed the stored ride: follow it rather than fight it. */
  syncFromStore(): void {
    const stored = loadActiveRide(this.deps.store, this.deps.now());
    if (!stored && this.state.ride) {
      this.stopWork();
      this.set({ phase: "ended", ride: null, fatal: null, confirming: false, reading: false });
      return;
    }
    if (stored && stored.sessionId !== this.state.ride?.sessionId) {
      this.stopWork();
      this.set({ phase: "active", ride: stored, view: stored.lastView, viewAt: stored.lastViewAt,
        fatal: null, lastError: null, restored: true, needsRead: true, confirming: false, reading: false, creationReplaying: false });
      if (this.deps.isVisible()) void this.refresh();
    }
  }

  /* ------------------------------------------------------------- mutations */

  async confirm(vehicleId: string): Promise<void> {
    const ride = this.state.ride;
    if (!ride || this.state.phase !== "active" || this.state.confirming) return;
    const generation = this.generation;
    this.set({ confirming: true });
    try {
      const view = await this.deps.api.confirmVehicle(ride.sessionId, ride.token, vehicleId);
      if (generation !== this.generation) return;
      this.cancelRead();
      this.set({ reading: false });
      this.apply(view);
    } catch (error) {
      if (generation !== this.generation) return;
      const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
      this.cancelRead();
      this.set({ reading: false });
      this.onFailure(failure);
      // A GET started before the mutation cannot resolve an ambiguous confirmation.
      if (failure.isAmbiguous) await this.refresh();
    } finally {
      if (generation === this.generation) this.set({ confirming: false });
    }
    if (generation === this.generation && this.state.phase === "active") this.scheduleNext();
  }

  reject(vehicleId: string): void {
    const ride = this.state.ride;
    if (!ride || ride.rejected.includes(vehicleId)) return;
    const updated = { ...ride, rejected: [...ride.rejected, vehicleId] };
    saveActiveRide(this.deps.store, updated);
    this.set({ ride: updated });
  }

  /** Ends the ride on the server when it can, and here in every case. */
  async end(): Promise<void> {
    const ride = this.state.ride;
    if (!ride || this.state.phase !== "active") return;
    this.stopWork();
    const generation = this.generation;
    this.set({ phase: "ending", confirming: false, reading: false });
    for (let attempt = 0; attempt < 2; attempt += 1) {
      try {
        await this.deps.api.endSession(ride.sessionId, ride.token);
        break;
      } catch (error) {
        const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
        // Already gone is ended. A failure past the retry leaves it to the server's expiry.
        if (DEFINITIVE_END.has(failure.failure) || !failure.isTransient) break;
      }
    }
    if (generation !== this.generation) return;
    if (this.adoptReplacement()) return;
    clearActiveRide(this.deps.store);
    this.set({ phase: "ended", ride: null, lastError: null });
  }

  /** Forget a finished ride's screen and go back to idle. */
  reset(): void {
    if (this.state.ride) return;
    this.set({ phase: "idle", view: null, viewAt: null, fatal: null, lastError: null, restored: false });
  }

  private finish(reason: TransitFailure): void {
    if (this.adoptReplacement()) return;
    this.stopWork();
    clearActiveRide(this.deps.store);
    this.set({ phase: "ended", ride: null, fatal: reason, confirming: false, reading: false });
  }

  private stopWork(): void {
    this.cancelTimer();
    this.cancelRead();
    this.generation += 1;
    this.retryAt = 0;
    this.recoveryStartedAt = null;
  }

  dispose(): void {
    this.stopWork();
    this.listeners.clear();
  }
}
