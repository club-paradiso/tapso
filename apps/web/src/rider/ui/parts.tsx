import { useEffect, useId, useLayoutEffect, useReducer, useRef, type ReactNode } from "react";
import type { TransitFailure } from "../core/api.ts";
import type { Translate } from "../core/i18n.ts";
import { IconAlert, IconChevron, IconOffline } from "./Icons.tsx";

export type Tone = "live" | "prepare" | "next" | "arrival" | "checking" | "degraded" | "neutral";

export function Status({ tone, children, icon }: { tone: Tone; children: ReactNode; icon?: ReactNode }) {
  return (
    <span className="status" data-tone={tone}>
      {icon ?? <span className="mark" aria-hidden="true" />}
      {children}
    </span>
  );
}

export function RouteBadge({ number, large = false }: { number: string; large?: boolean }) {
  return <span className={`route-badge${large ? " large" : ""}`}>{number}</span>;
}

/** A printed notice: a rule at the left, a word or two of title, no box. */
export function Banner({ tone = "neutral", title, children, action, icon }: { tone?: Tone; title?: string; children?: ReactNode; action?: ReactNode; icon?: ReactNode }) {
  return (
    <div className="note" data-tone={tone}>
      {icon}
      <div>
        {title && <strong>{title}</strong>}
        {children}
      </div>
      {action && <div className="note-action">{action}</div>}
    </div>
  );
}

/** A failure explained the way the native app explains it (`live.error.*`). */
export function FailureBanner({ failure, t, action }: { failure: TransitFailure; t: Translate; action?: ReactNode }) {
  const offline = failure.failure === "offline";
  return (
    <div role="status">
      <Banner
        tone={offline ? "degraded" : "checking"}
        icon={offline ? <IconOffline size={18} /> : <IconAlert size={18} />}
        title={t(`${failure.copyKey}.title`)}
        action={action}
      >
        {t(`${failure.copyKey}.body`)}
      </Banner>
    </div>
  );
}

export function Empty({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="empty">
      <strong>{title}</strong>
      {children}
    </div>
  );
}

export function Loading({ label, rows = 4 }: { label: string; rows?: number }) {
  return (
    <div role="status" aria-live="polite">
      <span className="sr-only">{label}</span>
      {Array.from({ length: rows }, (_, index) => <div key={index} className="skeleton" aria-hidden="true" />)}
    </div>
  );
}

export function Chevron() {
  return <IconChevron size={18} />;
}

/**
 * A modal sheet: focus moves in and is trapped, Escape and the scrim close it,
 * and focus returns to what opened it.
 */
export function Sheet({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const titleId = useId();
  // Parent renders can replace the callback while the dialog is open.
  // Capture and restore the opener only once per open dialog.
  const close = useRef(onClose);
  useLayoutEffect(() => { close.current = onClose; }, [onClose]);
  useLayoutEffect(() => {
    const opener = document.activeElement as HTMLElement | null;
    const node = ref.current!;
    const focusables = () => [...node.querySelectorAll<HTMLElement>("button, [href], input, select, [tabindex]:not([tabindex='-1'])")].filter((el) => !el.hasAttribute("disabled"));
    focusables()[0]?.focus();
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        close.current();
      } else if (event.key === "Tab") {
        const list = focusables();
        if (list.length === 0) return;
        const first = list[0]!;
        const last = list[list.length - 1]!;
        if (event.shiftKey && document.activeElement === first) {
          event.preventDefault();
          last.focus();
        } else if (!event.shiftKey && document.activeElement === last) {
          event.preventDefault();
          first.focus();
        }
      }
    };
    document.addEventListener("keydown", onKey);
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.removeEventListener("keydown", onKey);
      document.body.style.overflow = previousOverflow;
      opener?.focus?.();
    };
  }, []);
  return (
    <div className="sheet-scrim" onMouseDown={(event) => { if (event.target === event.currentTarget) onClose(); }}>
      <div className="sheet" role="dialog" aria-modal="true" aria-labelledby={titleId} ref={ref}>
        <h2 id={titleId}>{title}</h2>
        {children}
      </div>
    </div>
  );
}

/** "방금", "12초 전", "3분 전": how long ago this browser received something. */
export function ago(t: Translate, at: number | null, now: number): string {
  if (at === null) return "—";
  const seconds = Math.max(0, Math.round((now - at) / 1_000));
  if (seconds < 5) return t("web.time.justNow");
  if (seconds < 60) return t("web.time.seconds", seconds);
  return t("web.time.minutes", Math.floor(seconds / 60));
}

/** A clock that re-renders its caller every `ms`. */
export function useNow(ms = 1_000): number {
  const [, force] = useStateTick();
  useEffect(() => {
    const timer = setInterval(force, ms);
    return () => clearInterval(timer);
  }, [ms, force]);
  return Date.now();
}

function useStateTick(): [number, () => void] {
  const [tick, bump] = useReducer((value: number) => value + 1, 0);
  return [tick, bump as () => void];
}

/** The last four characters of a Korean plate, the part riders compare at the door. */
export function Plate({ id }: { id: string }) {
  const tail = id.slice(-4);
  const head = id.slice(0, -4);
  return (
    <span className="plate num">
      {head}
      <span className="tail">{tail}</span>
    </span>
  );
}
