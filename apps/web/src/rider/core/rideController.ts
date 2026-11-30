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
  private readSeq = 0;
  private appliedSeq = 0;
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
  guidance(): RideGuidance | null {
    const { view, ride, isOffline } = this.state;
    if (!view || !ride || !view.selectedVehicleId) return null;
    return guidanceForRide(rideSignal(view, isOffline), ride.plan.destination.sequence - ride.plan.boarding.sequence);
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
      try {
        const { session } = await this.deps.api.createSession(input, { secret: attempt.secret, key: attempt.key });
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
        this.appliedSeq = ++this.readSeq;
        this.set({ phase: "active", ride, view, viewAt: now, creationReplaying: false, lastError: null });
        this.schedule(0);
        return ride;
      } catch (error) {
        const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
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

  /** Reads the session now; overlapping reads are cancelled, late answers dropped. */
  async refresh(): Promise<void> {
    const ride = this.state.ride;
    if (!ride || this.state.phase !== "active") return;
    this.cancelTimer();
    this.inflight?.abort();
    const controller = new AbortController();
    this.inflight = controller;
    const seq = ++this.readSeq;
    this.set({ reading: true });
    try {
      const view = await this.deps.api.readSession(ride.sessionId, ride.token, controller.signal);
      if (seq <= this.appliedSeq || this.state.ride?.sessionId !== ride.sessionId) return;
      this.appliedSeq = seq;
      this.apply(view);
    } catch (error) {
      if (controller.signal.aborted) return;
      this.onFailure(error);
    } finally {
      if (this.inflight === controller) {
        this.inflight = null;
        this.set({ reading: false });
        if (this.state.phase === "active") this.scheduleNext();
      }
    }
  }

  private apply(view: JourneySessionView): void {
    const ride = this.state.ride!;
    const now = this.deps.now();
    const { sessionToken: _ignored, ...clean } = view;
    const updated: ActiveRide = { ...ride, lastView: clean, lastViewAt: now, expiresAt: Date.parse(view.expiresAt) || ride.expiresAt };
    saveActiveRide(this.deps.store, updated);
    this.set({ ride: updated, view: clean, viewAt: now, lastError: null, isOffline: false });
  }

  private onFailure(error: unknown): void {
    const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
    if (DEFINITIVE_END.has(failure.failure)) {
      this.finish(failure);
      return;
    }
    this.set({ lastError: failure, isOffline: failure.failure === "offline" });
  }

  private scheduleNext(): void {
    const guidance = this.guidance();
    const now = this.deps.now();
    const trust = this.state.lastError ? "rechecking" : guidance?.trust ?? "rechecking";
    if (trust === "rechecking") this.recoveryStartedAt ??= now;
    else this.recoveryStartedAt = null;
    const remaining = this.state.view?.progress?.remainingStops ?? -1;
    let delay = pollInterval(trust, remaining, this.recoveryStartedAt === null ? null : now - this.recoveryStartedAt);
    const retryAfter = this.state.lastError?.retryAfterSeconds;
    if (retryAfter) delay = Math.max(delay, retryAfter * 1_000);
    this.schedule(delay);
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
    if (!visible) this.cancelTimer();
  }

  setOnline(online: boolean): void {
    this.set({ isOffline: !online });
    if (online && this.state.phase === "active" && this.deps.isVisible()) void this.refresh();
  }

  /** Another tab changed the stored ride: follow it rather than fight it. */
  syncFromStore(): void {
    const stored = loadActiveRide(this.deps.store, this.deps.now());
    if (!stored && this.state.ride) {
      this.stopWork();
      this.set({ phase: "ended", ride: null, fatal: null });
      return;
    }
    if (stored && stored.sessionId !== this.state.ride?.sessionId) {
      this.stopWork();
      this.set({ phase: "active", ride: stored, view: stored.lastView, viewAt: stored.lastViewAt, fatal: null, restored: true });
      if (this.deps.isVisible()) void this.refresh();
    }
  }

  /* ------------------------------------------------------------- mutations */

  async confirm(vehicleId: string): Promise<void> {
    const ride = this.state.ride;
    if (!ride || this.state.confirming) return;
    this.set({ confirming: true });
    try {
      const view = await this.deps.api.confirmVehicle(ride.sessionId, ride.token, vehicleId);
      this.appliedSeq = ++this.readSeq;
      this.apply(view);
    } catch (error) {
      const failure = error instanceof TransitFailure ? error : new TransitFailure("server");
      if (DEFINITIVE_END.has(failure.failure)) {
        this.finish(failure);
        return;
      }
      this.set({ lastError: failure });
      // Never assume either way: read what the server holds.
      if (failure.isAmbiguous) await this.refresh();
    } finally {
      this.set({ confirming: false });
    }
    if (this.state.phase === "active") this.scheduleNext();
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
    if (!ride) return;
    this.set({ phase: "ending" });
    this.stopWork();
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
    clearActiveRide(this.deps.store);
    this.set({ phase: "ended", ride: null, lastError: null });
  }

  /** Forget a finished ride's screen and go back to idle. */
  reset(): void {
    if (this.state.ride) return;
    this.set({ phase: "idle", view: null, viewAt: null, fatal: null, lastError: null, restored: false });
  }

  private finish(reason: TransitFailure): void {
    this.stopWork();
    clearActiveRide(this.deps.store);
    this.set({ phase: "ended", ride: null, fatal: reason });
  }

  private stopWork(): void {
    this.cancelTimer();
    this.inflight?.abort();
    this.inflight = null;
    this.recoveryStartedAt = null;
  }

  dispose(): void {
    this.stopWork();
    this.listeners.clear();
  }
}
