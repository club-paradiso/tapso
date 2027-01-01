import SwiftUI
import TapsoTransit

// Jeju's official timetables (`GET /v1/timetables`): dated, never live. They
// complement the live ride and never block it. The card says only what the
// server's view supports (`TimetableSummary`): today's first and last bus when
// a table's own day label covers today, the published times otherwise, and
// nothing when the official file is missing or contradicts itself. The as-of
// date is always on screen. Figma: no Figma component yet; drawn inside the screens.

struct TimetableCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let routeNumber: String
    let load: TimetableLoad?
    /// Tonight's reading of the same tables (`GET /v1/night-guard`); `nil` shows nothing extra.
    var nightGuard: TransitAPINightGuard? = nil
    /// Re-reads tonight's answer; called while the card is visible, at `validUntil`
    /// and at least once a minute, independently of the one-time timetable download.
    var onNightGuardRefresh: (() async -> Void)? = nil
    let onLoad: () -> Void
    let onShowAll: (TransitAPITimetable) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.xs) {
            // Its own endpoint and refresh: shown whatever state the table download is in.
            if nightGuard != nil || onNightGuardRefresh != nil {
                NightGuardSection(view: nightGuard, refresh: onNightGuardRefresh)
            }
            switch load {
            case .none, .loading?:
                HStack(spacing: TapsoSpace.xs) {
                    ProgressView()
                    Text("route.timetable.loading")
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textSecondary)
                }
            case .failed?:
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: TapsoSpace.xs))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: TapsoSpace.xs))
                layout {
                    Text("route.timetable.failed")
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Button("common.retry", action: onLoad)
                        .font(.tapso(.footnote, .semibold))
                        .frame(minHeight: 44)
                }
            case let .loaded(view)?:
                loaded(view, TimetableSummary.make(view))
            }
        }
        .padding(TapsoSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
        .accessibilityElement(children: .contain)
        .task(id: routeNumber) { if load == nil { onLoad() } }
    }

    @ViewBuilder
    private func loaded(_ view: TransitAPITimetable, _ summary: TimetableSummary) -> some View {
        Label(title(summary), systemImage: "calendar")
            .font(.tapso(.subheadline, .semibold))
            .foregroundStyle(TapsoColor.textPrimary)
        if summary.kind == .today, let holiday = summary.holidayName {
            Text(String(format: RideText.string("route.timetable.holiday"), holiday))
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
        }
        ForEach(Array((summary.lines + summary.additionalUndated).enumerated()), id: \.offset) { index, line in
            if index == summary.lines.count {
                Text("route.timetable.undated").font(.tapso(.subheadline, .semibold))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: TapsoSpace.xs) {
                    Text(verbatim: line.direction)
                        .font(.tapso(.footnote, .semibold))
                        .foregroundStyle(TapsoColor.textPrimary)
                        .lineLimit(2)
                    if let label = line.dayLabel {
                        Text(verbatim: label)
                            .font(.tapso(.caption2, .semibold))
                            .foregroundStyle(TapsoColor.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(TapsoColor.backgroundPrimary, in: Capsule())
                    }
                }
                Text(Self.firstLast(line))
                    .font(.tapso(.footnote).monospacedDigit())
                    .foregroundStyle(TapsoColor.textSecondary)
                if line.hasLaterConditional {
                    Text("route.timetable.laterConditional")
                        .font(.tapso(.caption))
                        .foregroundStyle(TapsoColor.textTertiary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        ForEach(summary.withheld, id: \.self) { direction in
            Text(verbatim: direction + " · " + RideText.string("route.timetable.withheld"))
                .font(.tapso(.footnote))
        }
        Text(String(format: RideText.string(summary.isStale ? "route.timetable.stale" : "route.timetable.asOf"), summary.asOf))
            .font(.tapso(.caption))
            // Slate text read 2.7:1 on the card; the stale wording carries the warning.
            .foregroundStyle(summary.isStale ? TapsoColor.textSecondary : TapsoColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        if view.services.contains(where: { $0.status == "ok" && !$0.trips.isEmpty }) {
            Button("route.timetable.showAll") { onShowAll(view) }
                .font(.tapso(.footnote, .semibold))
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("timetable-show-all")
        }
    }

    private func title(_ summary: TimetableSummary) -> LocalizedStringKey {
        switch summary.kind {
        case .today: "route.timetable.today"
        case .undated: "route.timetable.undated"
        case .otherDays: "route.timetable.otherDays"
        case .withheld: "route.timetable.withheld"
        case .unavailable: "route.timetable.unavailable"
        }
    }

    static func firstLast(_ line: TimetableSummary.Line) -> String {
        func end(_ trip: TransitAPITimetable.TripEnd) -> String {
            let from = String(format: RideText.string("route.timetable.from"), trip.from)
            return clock(trip.time) + " " + from + suffix(trip.to, trip.through, trip.time)
        }
        if let first = line.first, let last = line.last, first.time == last.time, line.dayLabel == "매일 (별도 운행 발표)" {
            return String(format: RideText.string("route.timetable.extra"), clock(first.time), first.from)
                + suffix(last.to, last.through, last.time)
        }
        return String(format: RideText.string("route.timetable.firstLast"), line.first.map(end) ?? "—", line.last.map(end) ?? "—")
    }

    static func suffix(_ to: String?, _ through: TransitAPITimetable.Run?, _ time: String) -> String {
        var text = to.map { " " + String(format: RideText.string("route.timetable.to"), $0) } ?? ""
        if let through, through.time != time {
            text += " · " + String(format: RideText.string("route.timetable.through"), through.to, clock(through.time), through.from)
        }
        return text
    }

    static func clock(_ time: String) -> String {
        let shown = TimetableClock.display(time)
        return shown.nextDay ? String(format: RideText.string("route.timetable.nextDay"), shown.text) : shown.text
    }
}

/// "공식 시간표 보기": the published times at one timepoint, for each table. Between
/// timepoints the table says nothing, and neither does TAPSO.
struct TimetableSheet: View {
    let view: TransitAPITimetable
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                TimetableSheetContent(view: view)
            }
            .background(TapsoColor.backgroundPrimary)
            .navigationTitle(Text(String(format: RideText.string("route.timetable.sheet.title"), view.routeNo)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") { dismiss() }
                }
            }
        }
    }
}

/// The sheet's body, apart from its navigation chrome, so it renders in snapshot evidence.
struct TimetableSheetContent: View {
    let view: TransitAPITimetable
    @State private var selection: [String: Int] = [:]

    private var services: [TransitAPITimetable.Service] {
        view.services.filter { $0.status == "ok" && !$0.trips.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            Text(String(format: RideText.string("route.timetable.sheet.source"), view.asOf))
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(services.enumerated()), id: \.offset) { position, service in
                serviceSection(service, key: "\(position)")
            }
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func serviceSection(_ service: TransitAPITimetable.Service, key: String) -> some View {
        let column = min(selection[key] ?? 0, max(0, service.timepoints.count - 1))
        let times = service.trips.compactMap { trip -> (String, Bool)? in
            guard column < trip.times.count, let time = trip.times[column] else { return nil }
            return (time, !(trip.conditions ?? []).isEmpty)
        }
        return VStack(alignment: .leading, spacing: TapsoSpace.sm) {
            Text(verbatim: service.direction)
                .font(.tapso(.headline))
                .foregroundStyle(TapsoColor.textPrimary)
            Text(verbatim: dayText(service))
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
            Picker(selection: Binding(get: { column }, set: { selection[key] = $0 })) {
                ForEach(Array(service.timepoints.enumerated()), id: \.offset) { index, name in
                    Text(verbatim: label(name, index: index, in: service.timepoints)).tag(index)
                }
            } label: {
                Text("route.timetable.sheet.timepoint")
            }
            .pickerStyle(.menu)
            if times.isEmpty {
                Text("route.timetable.sheet.none")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: TapsoSpace.xs), count: 4), alignment: .leading, spacing: TapsoSpace.xs) {
                    ForEach(Array(times.enumerated()), id: \.offset) { _, entry in
                        Text(verbatim: TimetableCard.clock(entry.0) + (entry.1 ? " *" : ""))
                            .font(.tapso(.footnote).monospacedDigit())
                            .foregroundStyle(entry.1 ? TapsoColor.textTertiary : TapsoColor.textPrimary)
                            // VoiceOver reads "조건부 운행", not "asterisk".
                            .accessibilityLabel(entry.1
                                ? Text(verbatim: String(format: RideText.string("route.timetable.a11y.conditional"), TimetableCard.clock(entry.0)))
                                : Text(verbatim: TimetableCard.clock(entry.0)))
                    }
                }
            }
            if service.hasConditionalTrips {
                Text("route.timetable.sheet.conditional")
                    .font(.tapso(.caption))
                    .foregroundStyle(TapsoColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(TapsoSpace.md)
        .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
    }

    private func dayText(_ service: TransitAPITimetable.Service) -> String {
        var parts: [String] = [service.dayLabel ?? RideText.string("route.timetable.sheet.noDay")]
        if let from = service.effectiveFrom {
            parts.append(String(format: RideText.string("route.timetable.sheet.effective"), from))
        }
        if let labels = service.serviceLabels, !labels.isEmpty {
            parts.append(labels.joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }

    /// A circular route names a timepoint twice: the second is told apart by its order.
    private func label(_ name: String, index: Int, in names: [String]) -> String {
        let occurrence = names[...index].filter { $0 == name }.count
        return names.filter { $0 == name }.count > 1 ? "\(name) (\(occurrence))" : name
    }
}

/// "오늘 밤 시간표": what the official tables say about the rest of tonight, one
/// line per direction a table can answer for. Schedule only, with its as-of
/// date; never a running bus, never green. Hidden once the server's answer is
/// past its `validUntil` (the status may have changed) or when no table answers.
struct NightGuardSection: View {
    let view: TransitAPINightGuard?
    var refresh: (() async -> Void)? = nil
    /// The fill behind the block: the page colour inside a card, Shore on its own.
    var surface: Color = TapsoColor.backgroundPrimary

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let view {
                let lines = NightGuardLine.lines(view, at: context.date)
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                        Label("nightGuard.title", systemImage: "moon.stars")
                            .font(.tapso(.footnote, .semibold))
                            .foregroundStyle(TapsoColor.textPrimary)
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: Self.text(line, localDate: view.localDate))
                                .font(.tapso(.footnote))
                                .foregroundStyle(TapsoColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(String(format: RideText.string("nightGuard.footnote"), view.asOf))
                            .font(.tapso(.caption))
                            .foregroundStyle(TapsoColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(TapsoSpace.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(surface, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("night-guard")
                }
            }
        }
        // Its own refresh path: at the answer's validUntil (or a minute after the
        // read, never sooner than 5 s), then at least a minute apart. A new answer
        // restarts the loop.
        .task(id: view?.evaluatedAt ?? "") {
            guard let refresh else { return }
            var next = view?.refreshDate(readAt: .now) ?? .now
            while !Task.isCancelled {
                let wait = max(0, next.timeIntervalSinceNow)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                guard !Task.isCancelled else { return }
                await refresh()
                next = Date.now.addingTimeInterval(TransitAPINightGuard.refreshFallbackSeconds)
            }
        }
    }

    /// Times read against the answer's own local date (`ScheduledTime.displayClock`):
    /// after midnight, yesterday's "24:10" is today's 00:10, not "next day".
    static func text(_ line: NightGuardLine, localDate: String) -> String {
        func clock(_ time: TransitAPINightGuard.ScheduledTime) -> String {
            let shown = time.displayClock(relativeTo: localDate)
            return shown.nextDay ? String(format: RideText.string("route.timetable.nextDay"), shown.text) : shown.text
        }
        switch line.kind {
        case let .departuresRemain(time):
            return String(format: RideText.string("nightGuard.remain"), line.direction, clock(time), time.at) + TimetableCard.suffix(time.to, time.through, time.table)
        case let .beforeFirst(time):
            return String(format: RideText.string("nightGuard.beforeFirst"), line.direction, clock(time), time.at) + TimetableCard.suffix(time.to, time.through, time.table)
        case let .lastDeparted(time):
            return String(format: RideText.string("nightGuard.lastDeparted"), line.direction, clock(time), time.at) + TimetableCard.suffix(time.to, time.through, time.table)
        case .uncertain:
            return String(format: RideText.string("nightGuard.uncertain"), line.direction)
        }
    }
}
