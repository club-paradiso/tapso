import SwiftUI
import TapsoTransit
import UserNotifications

// Home, and the last bus home (`docs/exec-plans/TAPSO_USEFULNESS_V5.md`, strand G).
// Home is one stop place the rider typed; it stays on the phone. The last-bus
// time is the official timetable's last departure from the route's starting
// stop (`HomeReturn` in the core): never a time at the rider's stop, never a
// running bus, and never mint.

/// A warning the rider asked for, as scheduled on this phone.
struct HomeWarning: Codable, Equatable {
    let routeNo: String
    /// The table's last departure, as published.
    let table: String
    let fireAt: Date
    let leadMinutes: Int

    func matches(_ row: HomeLastBus, now: Date) -> Bool {
        guard fireAt > now, routeNo == row.routeNo, case let .scheduled(departure) = row.advice else { return false }
        return abs(fireAt.addingTimeInterval(Double(leadMinutes) * 60).timeIntervalSince(departure.date)) < 1
    }
}

/// Schedules the one last-bus warning. A protocol so tests never touch the system centre.
@MainActor
protocol HomeWarningScheduling {
    /// False when the rider has not allowed notifications, or the request was refused.
    func schedule(at date: Date, title: String, body: String) async -> Bool
    func cancel() async
}

@MainActor
struct SystemHomeWarningScheduler: HomeWarningScheduling {
    static let identifier = "tapso.home.lastBus"

    func schedule(at date: Date, title: String, body: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        guard date.timeIntervalSinceNow > 0 else { return false }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
            return true
        } catch {
            return false
        }
    }

    func cancel() async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }
}

/// Home's row for home: register it once, then one tap to "the buses home".
struct HomeEntryRow: View {
    let home: SavedHome?
    let onGo: () -> Void
    let onSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.xxs) {
            Button(action: home == nil ? onSetup : onGo) {
                HStack(spacing: TapsoSpace.sm) {
                    Image(systemName: "house")
                        .font(.tapso(.title3))
                        .foregroundStyle(TapsoColor.decorative)
                        .frame(width: 40, height: 40)
                        .background(TapsoColor.decorativeFill, in: RoundedRectangle(cornerRadius: TapsoRadius.sm, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(home == nil ? "home.place.add.title" : "home.place.go.title")
                            .font(.tapso(.body, .semibold))
                            .foregroundStyle(TapsoColor.textPrimary)
                        Text(home.map { String(format: RideText.string("home.place.go.body"), $0.placeName) } ?? RideText.string("home.place.add.body"))
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textSecondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.tapso(.footnote, .bold))
                        .foregroundStyle(TapsoColor.textTertiary)
                }
                .padding(TapsoSpace.md)
                .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-place-entry")
            if home != nil {
                Button(action: onSetup) {
                    Text("home.place.change")
                        .font(.tapso(.footnote, .semibold))
                        .frame(minHeight: TapsoSize.minimumTouch)
                }
                .foregroundStyle(TapsoColor.decorative)
                .accessibilityIdentifier("home-place-change")
            }
        }
    }
}

/// "집에서 가까운 정류장이 어디예요?": the catalog search, ending in a saved place.
struct HomeSetupView: View {
    @Bindable var model: TapsoAppModel
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TapsoSpace.md) {
                QuestionTitle("home.place.setup.question")
                Label("home.place.setup.note", systemImage: "iphone")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.home != nil {
                    Button(role: .destructive) {
                        Task { await model.removeHome() }
                    } label: {
                        Label("home.place.remove", systemImage: "trash")
                            .font(.tapso(.subheadline, .semibold))
                            .frame(minHeight: TapsoSize.minimumTouch)
                    }
                    .accessibilityIdentifier("home-place-remove")
                }
            }
            .padding(.horizontal, TapsoSpace.gutter)
            .padding(.top, TapsoSpace.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let index = model.catalogIndex {
                CatalogDestinationSearchContent(
                    query: query,
                    index: index,
                    recentNames: model.library.recentDestinationNames,
                    generatedAt: index.catalog.generatedAt,
                    refreshFailed: model.catalogUpdateFailed,
                    // Home is a stop, not an address: nothing here is sent to a place search.
                    lookupPlaces: false,
                    onChoose: { model.saveHome($0) }
                )
            } else {
                CatalogPendingContent(
                    status: model.catalogStatus,
                    onRetry: { Task { await model.refreshCatalog() } },
                    onLive: { model.openLiveSearch() }
                )
            }
        }
        .task { if model.catalogIndex == nil { await model.refreshCatalog() } }
        .scrollDismissesKeyboard(.interactively)
        .background(TapsoColor.backgroundPrimary)
        .safeAreaInset(edge: .top) {
            HStack(spacing: TapsoSpace.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(TapsoColor.decorative)
                TextField("home.search.placeholder", text: $query)
                    .font(.tapso(.body))
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("home-place-query")
            }
            .padding(TapsoSpace.md)
            .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
            .padding(.horizontal, TapsoSpace.gutter)
            .padding(.vertical, TapsoSpace.xs)
            .background(TapsoColor.backgroundPrimary)
        }
        .onAppear { focused = true }
        .navigationTitle(Text("home.place.setup.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the timetable says about the last bus home, above the buses that go there.
/// A plain view over core values, so it renders in snapshots without a model.
struct HomeLastBusCard: View {
    /// One row per route number on the screen; empty while the tables load.
    let rows: [HomeLastBus]
    let loading: Bool
    let warning: HomeWarning?
    var warningDenied = false
    var countdownPinned = false
    var countdownAvailable = false
    var leadMinutes = HomeReturn.defaultLeadMinutes
    var now = Date()
    let onWarn: (HomeLastBus) -> Void
    let onCancelWarning: () -> Void
    let onCountdown: (HomeLastBus) -> Void

    private var lastChance: HomeLastBus? { HomeReturn.lastChance(rows) }
    private var passed: (row: HomeLastBus, departure: HomeLastBus.Departure)? {
        for row in rows {
            if case let .departureTimePassed(departure) = row.advice { return (row, departure) }
        }
        return nil
    }

    var body: some View {
        TapsoCard {
            VStack(alignment: .leading, spacing: TapsoSpace.sm) {
                Label("home.lastBus.title", systemImage: "moon.stars")
                    .font(.tapso(.subheadline, .bold))
                    .foregroundStyle(TapsoColor.textPrimary)
                if let row = lastChance, case let .scheduled(departure) = row.advice {
                    scheduled(row, departure)
                } else if loading {
                    HStack(spacing: TapsoSpace.xs) {
                        ProgressView()
                        Text("home.lastBus.loading")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textSecondary)
                    }
                } else if let passed {
                    if let to = passed.departure.to { line(String(format: RideText.string("route.timetable.to"), to)) }
                    line(String(format: RideText.string("home.lastBus.passed"), passed.row.routeNo, RideText.clock(passed.departure.table, departure: passed.departure.date, now: now)))
                } else if !rows.contains(where: { $0.published != nil }) {
                    line(RideText.string("home.lastBus.unknown"))
                }
                ForEach(rows) { row in
                    if let trip = row.published {
                        let time = TimetableCard.clock(trip.table)
                        let end = TimetableCard.suffix(trip.to, nil, trip.table)
                        line(String(format: RideText.string("home.lastBus.published"), row.routeNo, time + end))
                        line(String(format: RideText.string("home.lastBus.origin"), trip.at))
                    }
                }
                if rows.contains(where: { $0.published != nil }) { line(RideText.string("home.lastBus.noDay")) }
                if let asOf = rows.compactMap(\.asOf).first {
                    Text(String(format: RideText.string("home.lastBus.asOf"), asOf))
                        .font(.tapso(.caption))
                        .foregroundStyle(TapsoColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("home-last-bus")
    }

    @ViewBuilder
    private func scheduled(_ row: HomeLastBus, _ departure: HomeLastBus.Departure) -> some View {
        Text(String(format: RideText.string("home.lastBus.scheduled"), row.routeNo, RideText.clock(departure.table, departure: departure.date, now: now)))
            .font(.tapso(.title3, .heavy))
            .foregroundStyle(TapsoColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        if let to = departure.to { line(String(format: RideText.string("route.timetable.to"), to)) }
        line(String(format: RideText.string("home.lastBus.origin"), departure.at))
        if row.directionAmbiguous {
            line(RideText.string("home.lastBus.ambiguous"))
        }
        if let warning, warning.matches(row, now: now) {
            HStack(spacing: TapsoSpace.sm) {
                Label(String(format: RideText.string("home.lastBus.warn.on"), Self.clock(warning.fireAt)), systemImage: "bell.fill")
                    .font(.tapso(.footnote, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                Spacer(minLength: 0)
                Button("home.lastBus.warn.cancel", action: onCancelWarning)
                    .font(.tapso(.footnote, .semibold))
                    .frame(minHeight: TapsoSize.minimumTouch)
                    .accessibilityIdentifier("home-last-bus-warn-cancel")
            }
        } else if HomeReturn.warningDate(for: row, leadMinutes: leadMinutes, now: now) != nil {
            Button { onWarn(row) } label: {
                Label(String(format: RideText.string("home.lastBus.warn"), leadMinutes), systemImage: "bell")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("home-last-bus-warn")
        }
        if warningDenied {
            line(RideText.string("home.lastBus.warn.denied"))
        }
        if countdownAvailable, !countdownPinned {
            Button { onCountdown(row) } label: {
                Label("home.lastBus.countdown", systemImage: "lock.iphone")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("home-last-bus-countdown")
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.tapso(.footnote))
            .foregroundStyle(TapsoColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// `HH:mm` in Jeju time, whatever the phone's zone.
    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
