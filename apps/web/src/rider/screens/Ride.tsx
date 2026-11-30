import { useEffect, useMemo, useRef, useState, type ReactElement } from "react";
import { useApp, useCatalog, useRide } from "../app/context.tsx";
import { guidanceForRide, proposals, rideSignal, type RideGuidance, type RideMoment } from "../core/guidance.ts";
import type { JourneyPlan } from "../core/rideStore.ts";
import { IconAlert, IconBell, IconBus, IconCheck, IconOffline, IconRefresh, IconUturn, IconWalk } from "../ui/Icons.tsx";
import { ago, Banner, Empty, FailureBanner, Plate, RouteBadge, Sheet, Status, useNow, type Tone } from "../ui/parts.tsx";
import { NightGuardCard, TimetableCard } from "../ui/Schedule.tsx";
import { useWakeLock } from "../ui/useWakeLock.ts";

const TONE_BY_ROLE: Record<RideGuidance["colorRole"], Tone> = {
  journeyActive: "live",
  journeyPrepare: "prepare",
  journeyNext: "next",
  journeyArrival: "arrival",
  journeyChecking: "checking",
  journeyDegraded: "degraded",
  neutral: "neutral",
};

export function Ride() {
  const { t, navigate, ride: controller } = useApp();
  const ride = useRide();
  const [endedPlan, setEndedPlan] = useState<JourneyPlan | null>(null);
  const [endedPassed, setEndedPassed] = useState(false);

  // Resume reading as soon as the screen is shown (a reload, a tab coming back).
  useEffect(() => {
    if (ride.phase === "active") controller.setVisible(document.visibilityState === "visible");
    // Only on mount: later changes are driven by the controller itself.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (ride.ride) {
    return ride.view?.selectedVehicleId
      ? <Guidance onEnded={(plan, passed) => { setEndedPlan(plan); setEndedPassed(passed); }} />
      : <VehicleCheck onEnded={(plan) => { setEndedPlan(plan); setEndedPassed(false); }} />;
  }

  if (endedPlan) {
    return (
      <>
        <div className="empty" style={{ paddingBottom: 16 }}>
          <span style={{ display: "inline-grid", placeItems: "center", width: 64, height: 64, borderRadius: 20, background: "var(--surface-2)", marginBottom: 12 }}>
            {endedPassed ? <IconUturn size={30} /> : <IconWalk size={30} />}
          </span>
          <strong>{endedPassed ? t("end.passed.title") : t("end.title")}</strong>
          {endedPassed ? t("end.passed.body") : t("end.body")}
        </div>
        <div style={{ display: "grid", gap: 12 }}>
          <NightGuardCard routeNo={endedPlan.routeNo} />
          <TimetableCard routeNo={endedPlan.routeNo} />
        </div>
        <div className="actions">
          <button type="button" className="button block" onClick={() => { controller.reset(); navigate({ name: "home" }); }}>{t("end.done")}</button>
        </div>
      </>
    );
  }

  if (ride.fatal && ride.phase === "ended") {
    return (
      <>
        <FailureBanner failure={ride.fatal} t={t} />
        <Empty title={t("web.ride.gone")} />
        <div className="actions">
          <button type="button" className="button block" onClick={() => { controller.reset(); navigate({ name: "home" }); }}>{t("end.done")}</button>
        </div>
      </>
    );
  }

  return (
    <>
      <Empty title={t("web.ride.none")} />
      <div className="actions">
        <button type="button" className="button block" onClick={() => navigate({ name: "search", query: "", mode: "place" })}>{t("web.home.search.placeholder")}</button>
      </div>
    </>
  );
}

function RideHeader({ plan }: { plan: JourneyPlan }) {
  const { t } = useApp();
  return (
    <div style={{ display: "flex", alignItems: "center", gap: 12, marginTop: 8 }}>
      <RouteBadge number={plan.routeNo} large />
      <div style={{ minWidth: 0 }}>
        <p className="eyebrow" style={{ margin: 0 }}>{t("web.options.direction", plan.terminus)}</p>
        <p style={{ margin: 0, fontWeight: 700, fontSize: "var(--t-lg)" }}>{t("ride.toDestination", plan.destination.name)}</p>
      </div>
    </div>
  );
}

function ReadStatus({ label }: { label: string }) {
  const { t, ride: controller } = useApp();
  const ride = useRide();
  const now = useNow(5_000);
  return (
    <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12, marginTop: 12 }}>
      <span className="fine">{t(label, ago(t, ride.viewAt, now))}</span>
      <button type="button" className="button small quiet" onClick={() => void controller.refresh()} aria-busy={ride.reading}>
        {ride.reading ? <span className="spinner" aria-hidden="true" /> : <IconRefresh size={18} />}
        {t("web.ride.refresh")}
      </button>
    </div>
  );
}

/* ------------------------------------------------------- vehicle check */

function VehicleCheck({ onEnded }: { onEnded: (plan: JourneyPlan) => void }) {
  const { t, ride: controller } = useApp();
  const ride = useRide();
  const [picked, setPicked] = useState<string | null>(null);
  const [cancelOpen, setCancelOpen] = useState(false);
  const plan = ride.ride!.plan;
  const view = ride.view;
  const rejected = useMemo(() => new Set(ride.ride!.rejected), [ride.ride]);
  const list = view ? proposals(view, rejected) : [];
  const neverObserved = view?.liveCoverage?.status === "never_observed";

  useEffect(() => {
    if (picked && !list.some((proposal) => proposal.vehicleId === picked)) setPicked(null);
  }, [list, picked]);

  return (
    <>
      <RideHeader plan={plan} />
      <h1 className="title" style={{ marginTop: 24 }}>{list.length > 0 ? t("check.choose.headline") : t("check.notFoundYet.headline")}</h1>
      <p className="muted" style={{ marginTop: 4 }}>{list.length > 0 ? t("check.choose.detail") : t("check.notFoundYet.detail", plan.routeNo)}</p>
      {ride.restored && <Banner tone="neutral">{t("web.ride.restored")}</Banner>}
      {neverObserved && <Banner tone="prepare" title={t("check.liveUnobserved.title")}>{t("check.liveUnobserved.body")}</Banner>}
      {ride.lastError && <FailureBanner failure={ride.lastError} t={t} />}

      <div role="radiogroup" aria-label={t("check.title")} style={{ marginTop: 16 }}>
        {list.map((proposal) => (
          <button
            key={proposal.vehicleId}
            type="button"
            role="radio"
            aria-checked={picked === proposal.vehicleId}
            className="vehicle"
            onClick={() => setPicked(proposal.vehicleId)}
          >
            <IconBus />
            <span className="row-main">
              <Plate id={proposal.vehicleId} />
              <span className="row-sub">
                {proposal.stopsAway === null ? t("check.position.unknown") : proposal.stopsAway === 0 ? t("check.position.atStop") : t("check.position.away", proposal.stopsAway)}
              </span>
            </span>
            {picked === proposal.vehicleId && <IconCheck />}
          </button>
        ))}
      </div>
      {list.length === 0 && view && (
        <div className="card" style={{ marginTop: 16, display: "flex", gap: 12, alignItems: "center" }} role="status">
          <span className="spinner" aria-hidden="true" />
          <span>{t("check.searching.detail", plan.routeNo)}</span>
        </div>
      )}
      <ReadStatus label="web.check.lastRead" />

      <p className="fine" style={{ marginTop: 16 }}>{t("check.why.live")}</p>
      <div className="actions">
        <button
          type="button"
          className="button block"
          disabled={!picked || ride.confirming}
          aria-busy={ride.confirming}
          onClick={() => picked && void controller.confirm(picked)}
        >
          {ride.confirming ? <span className="spinner" aria-hidden="true" /> : null}
          {t("check.confirm")}
        </button>
        {list.length > 0 && (
          <button type="button" className="button block quiet" onClick={() => { list.forEach((proposal) => controller.reject(proposal.vehicleId)); setPicked(null); void controller.refresh(); }}>
            {t("check.choose.none")}
          </button>
        )}
        <button type="button" className="text-button" style={{ justifySelf: "center" }} onClick={() => setCancelOpen(true)}>{t("web.check.cancel")}</button>
      </div>
      {cancelOpen && (
        <Sheet title={t("web.ride.end.confirm.title")} onClose={() => setCancelOpen(false)}>
          <div className="actions">
            <button type="button" className="button block danger" onClick={() => { setCancelOpen(false); void controller.end().then(() => onEnded(plan)); }}>{t("web.check.cancel")}</button>
            <button type="button" className="button block quiet" onClick={() => setCancelOpen(false)}>{t("common.keepRiding")}</button>
          </div>
        </Sheet>
      )}
    </>
  );
}

/* ------------------------------------------------------------ guidance */

const MOMENT_ICON: Partial<Record<RideMoment, ReactElement>> = {
  nextStop: <IconBell size={18} />,
  arrived: <IconWalk size={18} />,
  passedDestination: <IconUturn size={18} />,
  offline: <IconOffline size={18} />,
  vehicleLost: <IconAlert size={18} />,
  delayed: <IconAlert size={18} />,
};

function trustLabel(moment: RideMoment, estimated: boolean, t: ReturnType<typeof useApp>["t"]): string {
  if (estimated) return t("trust.qualifier.estimated");
  switch (moment) {
    case "offline": return t("trust.data.offline");
    case "vehicleLost": return t("trust.vehicle.lost");
    case "delayed": return t("trust.data.delayed");
    case "checking": return t("trust.data.checking");
    default: return t("trust.data.live");
  }
}

function Guidance({ onEnded }: { onEnded: (plan: JourneyPlan, passed: boolean) => void }) {
  const { t, ride: controller } = useApp();
  const ride = useRide();
  const catalog = useCatalog();
  const [endOpen, setEndOpen] = useState(false);
  const wake = useWakeLock();
  const plan = ride.ride!.plan;
  const view = ride.view!;
  const rideLength = plan.destination.sequence - plan.boarding.sequence;
  const guidance = guidanceForRide(rideSignal(view, ride.isOffline), rideLength);
  const tone = TONE_BY_ROLE[guidance.colorRole];
  const remaining = view.progress?.remainingStops ?? -1;
  const waiting = guidance.stopsBeforeBoarding !== null;
  const shown = guidance.stopsBeforeBoarding ?? remaining;
  const announce = useMilestoneAnnouncement(guidance, view.id, t);

  // The stops of this ride, from a little before boarding to the destination.
  const stops = useMemo(() => {
    const route = catalog.index?.routeById(plan.routeId);
    const all = route && catalog.index ? catalog.index.routeStops(route) : [];
    const from = Math.max(0, all.findIndex((stop) => stop.sequence === plan.boarding.sequence) - 2);
    const to = all.findIndex((stop) => stop.sequence === plan.destination.sequence);
    return to >= 0 ? all.slice(from, to + 1) : [];
  }, [catalog.index, plan]);

  const current = view.progress?.currentStopSequence ?? null;
  const showBus = current !== null && guidance.count !== "hidden" && view.reliability?.position !== "unavailable";
  const busTone = guidance.count === "live" ? "live" : "degraded";

  return (
    <div className="ride-layout">
      <div>
        <RideHeader plan={plan} />
        <section className="ride-hero" data-role={guidance.colorRole} aria-labelledby="ride-headline">
          <p className="eyebrow" style={{ display: "flex", alignItems: "center", gap: 8 }}>
            <Status tone={tone} icon={MOMENT_ICON[guidance.moment]}>{t(guidance.copy.eyebrow)}</Status>
          </p>
          {guidance.count !== "hidden" && shown >= 0 && (
            <p className="hero-count" data-last-known={guidance.count === "lastKnown"}>
              <span className="n">{shown}</span>
              <span className="unit">
                {waiting
                  ? t(guidance.count === "lastKnown" ? "count.beforeBoarding.lastKnown.long" : "count.beforeBoarding.long", shown)
                  : t(guidance.count === "lastKnown" ? "count.lastKnown.long" : "count.unit.long", shown)}
              </span>
            </p>
          )}
          <h1 className="hero-headline" id="ride-headline">{t(guidance.copy.headline)}</h1>
          <p className="hero-detail">{t(guidance.copy.detail)}</p>
          {waiting && <p className="hero-detail" style={{ marginTop: 6 }}>{t("ride.waiting.rideLength", rideLength)}</p>}
          {/* A degraded moment already says what is wrong in its eyebrow; the data word is shown only when it adds something. */}
          {(guidance.trust === "live" || guidance.trust === "estimated") && (
            <div className="hero-meta">
              <Status tone="live">{trustLabel(guidance.moment, guidance.trust === "estimated", t)}</Status>
            </div>
          )}
          <ReadStatus label="web.ride.lastUpdate" />
        </section>
        <p className="sr-only" aria-live={announce.assertive ? "assertive" : "polite"} role="status">{announce.text}</p>

        {ride.lastError && <FailureBanner failure={ride.lastError} t={t} />}

        {(guidance.recovery === "finishRide" || guidance.recovery === "getOffAndReturn") && (
          <div className="actions">
            <button type="button" className="button block" onClick={() => void controller.end().then(() => onEnded(plan, guidance.moment === "passedDestination"))}>
              {guidance.recovery === "finishRide" ? t("ride.gotOff") : t("ride.passed.end")}
            </button>
          </div>
        )}

        <dl className="facts">
          <div className="fact"><dt>{t("web.ride.boarding")}</dt><dd>{plan.boarding.name}</dd></div>
          <div className="fact"><dt>{t("web.ride.destination")}</dt><dd>{plan.destination.name}</dd></div>
          <div className="fact" style={{ gridColumn: "1 / -1" }}>
            <dt>{t("trust.vehicle.confirmed")}</dt>
            <dd><Plate id={view.selectedVehicleId!} /></dd>
          </div>
        </dl>

        <Banner tone="neutral">
          {t("web.ride.foreground")}
        </Banner>
        <label className="toggle">
          <span>
            {t("web.ride.wakeLock")}
            <span className="fine" style={{ display: "block" }}>
              {wake.supported ? (wake.active ? t("web.ride.wakeLock.on") : "") : t("web.ride.wakeLock.unsupported")}
            </span>
          </span>
          <input type="checkbox" checked={wake.wanted} disabled={!wake.supported} onChange={(event) => wake.setWanted(event.target.checked)} />
        </label>
      </div>

      <div className="ride-side">
        <h2 className="section-title">{t("web.ride.stops")}</h2>
        <ol className="rail" aria-label={t("web.ride.stops")}>
          {stops.map((stop) => {
            const role = stop.sequence === plan.boarding.sequence ? "boarding" : stop.sequence === plan.destination.sequence ? "destination" : undefined;
            const busHere = showBus && stop.sequence === current;
            const travelled = current !== null && stop.sequence < current;
            const label = role === "boarding" ? t("web.ride.boarding") : role === "destination" ? t("ride.getOffHere") : busHere ? t("web.ride.current") : "";
            return (
              <li key={stop.sequence} data-role={role} data-travelled={travelled} data-dim={stop.sequence < plan.boarding.sequence}>
                {busHere ? (
                  <span className="rail-bus" data-tone={busTone} aria-hidden="true"><IconBus size={16} /></span>
                ) : (
                  <span className="rail-node" aria-hidden="true" />
                )}
                <span className="rail-name">
                  {stop.name}
                  {busHere && <span className="sr-only">, {t("web.ride.current")}{guidance.count === "lastKnown" ? `, ${t("count.lastKnown")}` : ""}</span>}
                </span>
                <span className="rail-tag">{label}</span>
              </li>
            );
          })}
        </ol>
        <div className="actions">
          <button type="button" className="button block danger" onClick={() => setEndOpen(true)}>{t("web.ride.end")}</button>
        </div>
      </div>

      {endOpen && (
        <Sheet title={t("web.ride.end.confirm.title")} onClose={() => setEndOpen(false)}>
          <p className="muted">{t("web.ride.end.confirm.body")}</p>
          <div className="actions">
            <button type="button" className="button block" onClick={() => { setEndOpen(false); void controller.end().then(() => onEnded(plan, false)); }}>{t("web.ride.end")}</button>
            <button type="button" className="button block quiet" onClick={() => setEndOpen(false)}>{t("common.keepRiding")}</button>
          </div>
        </Sheet>
      )}
    </div>
  );
}

/**
 * Says the moment when it changes, never on every poll. A get-off milestone
 * is announced assertively and buzzes once (where the browser can vibrate);
 * uncertain states are announced politely and never buzz.
 */
function useMilestoneAnnouncement(guidance: RideGuidance, sessionId: string, t: ReturnType<typeof useApp>["t"]): { text: string; assertive: boolean } {
  const fired = useRef(new Set<string>());
  const last = useRef<RideMoment | null>(null);
  const [state, setState] = useState({ text: "", assertive: false });
  useEffect(() => {
    if (last.current === guidance.moment) return;
    last.current = guidance.moment;
    const milestone = guidance.milestone;
    const key = milestone ? `${sessionId}:${milestone}` : null;
    const isNew = key !== null && !fired.current.has(key);
    if (key) fired.current.add(key);
    setState({ text: `${t(guidance.copy.headline)}. ${t(guidance.copy.detail)}`, assertive: isNew });
    if (isNew && typeof navigator.vibrate === "function") {
      try {
        navigator.vibrate(milestone === "prepare" ? [120] : milestone === "nextStop" ? [200, 100, 200] : [300, 120, 300, 120, 300]);
      } catch {
        // Vibration is a courtesy; its absence changes nothing on screen.
      }
    }
  }, [guidance.moment, guidance.milestone, guidance.copy.headline, guidance.copy.detail, sessionId, t]);
  return state;
}
