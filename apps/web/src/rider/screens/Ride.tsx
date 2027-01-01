import { stopLabel } from "../core/catalog.ts";
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useApp, useCatalog, useRide } from "../app/context.tsx";
import { proposals, type RideGuidance, type RideMoment } from "../core/guidance.ts";
import type { JourneyPlan } from "../core/rideStore.ts";
import { IconBus, IconRefresh } from "../ui/Icons.tsx";
import { ago, Banner, Empty, FailureBanner, Plate, RouteBadge, Sheet, useNow } from "../ui/parts.tsx";
import { NightGuardCard, TimetableCard } from "../ui/Schedule.tsx";
import { useWakeLock } from "../ui/useWakeLock.ts";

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
      ? <Guidance key={ride.ride.sessionId} onEnded={(plan, passed) => { setEndedPlan(plan); setEndedPassed(passed); }} />
      : <VehicleCheck key={ride.ride.sessionId} onEnded={(plan) => { setEndedPlan(plan); setEndedPassed(false); }} />;
  }

  if (endedPlan) {
    return (
      <>
        <RideHeader plan={endedPlan} />
        <h1 className="page-title" style={{ marginTop: 24 }}>{endedPassed ? t("end.passed.title") : t("end.title")}</h1>
        <p className="muted" style={{ marginTop: 6 }}>{endedPassed ? t("end.passed.body") : t("end.body")}</p>
        <NightGuardCard routeNo={endedPlan.routeNo} />
        <TimetableCard routeNo={endedPlan.routeNo} />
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
    <div className="plan-head">
      <RouteBadge number={plan.routeNo} large />
      <div>
        <p className="kicker">{t("web.options.direction", stopLabel(plan.terminus))}</p>
        <strong>{t("ride.toDestination", stopLabel(plan.destination.name))}</strong>
      </div>
    </div>
  );
}

function ReadStatus({ label, inSign = false, lead = null }: { label: string; inSign?: boolean; lead?: ReactNode }) {
  const { t, ride: controller } = useApp();
  const ride = useRide();
  const now = useNow(5_000);
  return (
    <div className={inSign ? "sign-foot" : "read-status"}>
      <span>{lead}{t(label, ago(t, ride.viewAt, now))}</span>
      <button type="button" className="text-button" onClick={() => void controller.refresh()} aria-busy={ride.reading}>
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
  const list = view && !ride.needsRead && !ride.lastError && !ride.isOffline ? proposals(view, rejected) : [];
  const neverObserved = view?.liveCoverage?.status === "never_observed";

  useEffect(() => {
    if (picked && !list.some((proposal) => proposal.vehicleId === picked)) setPicked(null);
  }, [list, picked]);

  return (
    <>
      <RideHeader plan={plan} />
      <h1 className="page-title" style={{ marginTop: 28 }}>{list.length > 0 ? t("check.choose.headline") : t("check.notFoundYet.headline")}</h1>
      <p className="muted" style={{ marginTop: 6 }}>{list.length > 0 ? t("check.choose.detail") : t("check.notFoundYet.detail", plan.routeNo)}</p>
      {ride.restored && <Banner tone="neutral">{t("web.ride.restored")}</Banner>}
      {neverObserved && <Banner tone="prepare" title={t("check.liveUnobserved.title")}>{t("check.liveUnobserved.body")}</Banner>}
      {ride.lastError && <FailureBanner failure={ride.lastError} t={t} />}

      <div role="radiogroup" aria-label={t("check.title")}>
      <ul className="list ruled">
        {list.map((proposal) => (
          <li key={proposal.vehicleId}>
            <button
              type="button"
              role="radio"
              aria-checked={picked === proposal.vehicleId}
              className="choice vehicle"
              onClick={() => setPicked(proposal.vehicleId)}
            >
              <span className="ring" aria-hidden="true" />
              <span className="row-main">
                <Plate id={proposal.vehicleId} />
                <span className="row-sub">
                  {proposal.stopsAway === null ? t("check.position.unknown") : proposal.stopsAway === 0 ? t("check.position.atStop") : t("check.position.away", proposal.stopsAway)}
                </span>
              </span>
            </button>
          </li>
        ))}
      </ul>
      </div>
      {list.length === 0 && view && (
        <div role="status">
          <Banner icon={<span className="spinner" aria-hidden="true" />}>{t("check.searching.detail", plan.routeNo)}</Banner>
        </div>
      )}
      <ReadStatus label="web.check.lastRead" />

      <p className="fine" style={{ marginTop: 20 }}>{t("check.why.live")}</p>
      <div className="actions">
        <button
          type="button"
          className="button block"
          disabled={!list.some(proposal => proposal.vehicleId === picked) || ride.confirming}
          aria-busy={ride.confirming}
          onClick={() => picked && void controller.confirm(picked)}
        >
          {ride.confirming ? <span className="spinner" aria-hidden="true" /> : null}
          {t("check.confirm")}
        </button>
        <div className="link-row">
          {list.length > 0 && (
            <button type="button" className="text-button" onClick={() => { list.forEach((proposal) => controller.reject(proposal.vehicleId)); setPicked(null); void controller.refresh(); }}>
              {t("check.choose.none")}
            </button>
          )}
          <button type="button" className="text-button" onClick={() => setCancelOpen(true)}>{t("web.check.cancel")}</button>
        </div>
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
  const guidance = controller.guidance(ride)!;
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
        <section className="sign" data-role={guidance.colorRole} aria-labelledby="ride-headline">
          <p className="sign-moment"><span className="mark" aria-hidden="true" />{t(guidance.copy.eyebrow)}</p>
          {guidance.count !== "hidden" && shown >= 0 && (
            <p className="sign-count" data-last-known={guidance.count === "lastKnown"}>
              <span className="n">{shown}</span>
              <span className="unit">
                {waiting
                  ? t(guidance.count === "lastKnown" ? "count.beforeBoarding.lastKnown.long" : "count.beforeBoarding.long", shown)
                  : t(guidance.count === "lastKnown" ? "count.lastKnown.long" : "count.unit.long", shown)}
              </span>
            </p>
          )}
          <h1 className="sign-headline" id="ride-headline">{t(guidance.copy.headline)}</h1>
          <p className="sign-detail">{t(guidance.copy.detail)}</p>
          {waiting && <p className="sign-detail">{t("ride.waiting.rideLength", rideLength)}</p>}
          {/* The data word only where it adds something: a degraded moment already names what is wrong. */}
          <ReadStatus
            label="web.ride.lastUpdate"
            inSign
            lead={guidance.trust === "live" || guidance.trust === "estimated" ? <><span className="live-word">{trustLabel(guidance.moment, guidance.trust === "estimated", t)}</span>{" · "}</> : null}
          />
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

        <dl className="ticket">
          <div><dt>{t("web.ride.boarding")}</dt><dd>{stopLabel(plan.boarding.name)}</dd></div>
          <div><dt>{t("web.ride.destination")}</dt><dd>{stopLabel(plan.destination.name)}</dd></div>
          <div><dt>{t("trust.vehicle.confirmed")}</dt><dd><Plate id={view.selectedVehicleId!} /></dd></div>
        </dl>

        <label className="toggle">
          <span>
            {t("web.ride.wakeLock")}
            <span className="fine">
              {wake.supported ? (wake.active ? t("web.ride.wakeLock.on") : "") : t("web.ride.wakeLock.unsupported")}
            </span>
          </span>
          <input type="checkbox" checked={wake.wanted} disabled={!wake.supported} onChange={(event) => wake.setWanted(event.target.checked)} />
        </label>
        <Banner>{t("web.ride.foreground")}</Banner>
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
                  {stopLabel(stop.name)}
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
