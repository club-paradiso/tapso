# Web rider design system

Source of truth in code: `apps/web/src/rider/styles/rider.css` (tokens and components) and `apps/web/src/rider/ui/`. Colour values come from Design System V3 "basalt" (`design/tokens/tokens.json`); nothing here invents a palette or touches the logo.

## Direction

A Jeju bus stop sign and a printed timetable, not an app template (second design, 2026-11-30, after owner feedback that the first read as generic AI output). Hairline rules and heavy 2 px section rules instead of cards; one dark **destination-sign band** for the ride, readable at arm's length in sunlight; route numbers on square-cut plates; tabular numerals; underlined tabs; notices as left-ruled print, not boxes; one filled button per screen.

## Principles

1. **One meaning per colour.** Mint (`#2FC7AA`, text `#097666`) marks observed live data and nothing else: the live pill, the rail's bus marker, the active ride accent. Controls are neutral: basalt ink on light, shore on dark. This settles `CURRENT_STATE.md` open decision 1 for the web only.
2. **Never colour alone.** Every state has a word and, where useful, an icon (`Status` pill). The rail has a screen-reader text equivalent; the last-known count says "마지막 확인".
3. **The count is the hero, and only when it is safe.** 76–120 px tabular numerals; dimmed and relabelled when last-known; absent when the moment is `checking`, `arrived` or `passed`.
4. **Calm by default.** Motion only for sheet entry, state change and a live-dot pulse; all of it off under `prefers-reduced-motion`. The bus marker jumps between observed stops and never animates through stops nobody observed.
5. **Progressive disclosure.** Route options collapse per number; the full timetable is a disclosure.

## Tokens

| Group | Token | Light | Dark | Use |
|---|---|---|---|---|
| Surface | `--surface` / `--surface-2` / `--surface-3` | `#FFFFFF` / `#F3F5F4` / `#FFFFFF` | `#0F171A` / `#172124` / `#1F2B2F` | page / shore cards, fields / sheets |
| Text | `--ink` / `--ink-2` / `--ink-3` | `#0F171A` / `#56636A` / `#5C686E` | `#EEF2F1` / `#A9B6BA` / `#8C999E` | primary / secondary / hints |
| Line | `--line` | `#E1E6E4` | `#2A373B` | dividers |
| Live (data only) | `--live` / `--live-ink` | `#2FC7AA` / `#097666` | `#2FC7AA` / `#2FC7AA` | observed live data |
| Prepare | `--prepare` | `#F4B84A` | `#F4B84A` | two stops left |
| Next | `--next` | `#C93C3C` | `#FF7A6E` | next stop / passed |
| Arrival, destination | `--arrival`, `--tangerine` | `#F7972F` | `#F7972F` | arrival moment, destination node |
| Checking | `--checking` | `#4389EF` | `#5B9BFF` | rechecking |
| Degraded | `--degraded` | `#8A9AA3` | `#9FB0B8` | delayed, lost, offline |
| Control | `--control` / `--on-control` | `#0F171A` / `#FFFFFF` | `#EEF2F1` / `#0F171A` | primary buttons, focus ring |
| Space | `--s-1…--s-10` | 4, 8, 12, 16, 20, 24, 32, 40 px; gutter 20 | | tokens.json `space` |
| Radius | `--r-plate` / `--r-control` / `--r-sheet` | 6 / 10 / 16 px | | deliberately tighter than the native app's 12–28: signage, not cards |
| Size | `--touch` / `--button` / `--badge` | 44 / 56 / 30 px | | tokens.json `size` |
| Type | `--font` | Pretendard Variable 1.3.9, system fallbacks for ko/ja/zh | | tokens.json `typography` |
| Motion | `--dur` / `--ease` | 220 ms, `cubic-bezier(.2,.7,.2,1)` | | standard |

Wash colours (`--*-wash`) are the semantic colour at 10–18 % for state backgrounds. The ride hero maps `RideGuidance.colorRole` → `data-role` → accent bar and wash (`journeyActive`, `journeyPrepare`, `journeyNext`, `journeyArrival`, `journeyChecking`, `journeyDegraded`).

## Components

| Component | Code | Notes |
|---|---|---|
| App shell, top bar, tab bar / sidebar | `App.tsx`, `.shell .topbar .tabbar` | bottom tabs under 960 px, sidebar above; the ride tab appears only while a ride is open, with a live dot |
| Search field / launcher | `.search`, `.search-launch` | 56 px, clear button, `type=search` |
| Tabs | `.segmented` | underlined; place vs. number search (`role=tablist`) |
| Row, list, nested list | `.row`, `.list`, `.list.nested` | ≥ 60 px rows; collapsed groups use `<details>` |
| Route badge | `RouteBadge` | basalt fill, tabular digits; outlined in dark |
| Status word | `Status` | square mark + word in the semantic ink colour, no pill |
| Note, failure note | `Banner` (`.note`), `FailureBanner` | left rule in the tone colour; `live.error.*` copy shared with iOS |
| Journey rail | `.rail` | boarding ring, tangerine destination, bus marker only on an observed stop |
| Destination sign | `.sign` | basalt band; 6 px left bar in the moment colour; moment word with a square mark; count; headline; detail; last-read time and refresh |
| Ticket | `.ticket` | boarding, destination, confirmed plate as ruled label/value rows |
| Choice row | `.choice`, `Plate` | radio ring + label; vehicles, variants and boarding stops; plate tail outlined for comparison at the door |
| Timetable / NightGuard panels | `ui/Schedule.tsx`, `.panel` | heavy top rule, ruled rows, full timetable as a ruled grid |
| Sheet | `Sheet` | modal dialog, focus trap, Escape, focus return |
| Toggle, radio group, select | `.toggle`, `.radio-group`, `.select` | native inputs underneath |

## Responsive behaviour

Verified without horizontal overflow at 320, 375, 390, 430, 768, 1024 and 1440 px (browser test). Below 960 px: one column, bottom tab bar with safe-area insets. From 960 px: 240 px sidebar, content centred at up to 880 px; the ride screen splits into the hero and facts beside a sticky stop rail.

## Figma

Not updated in this operation. The Figma connector in this session has no access to TAPSO's file (`kkx04GvqOzHje7Dw5ikO9X`); it was not attempted. Handoff: create a "Web rider" page from the screenshots in `docs/validation/web-qa/2026-11-30/` and the token table above; the components map 1:1 to the table. No Figma change is claimed.
