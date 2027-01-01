import Foundation

// "Register home once; warn me before the last bus home." (owner request, 2026-12-02)
//
// What can be known, and what cannot:
//   - Home is a stop place the rider typed. It stays on the phone.
//   - Where the rider is comes from the rider or the ride, never from tracking.
//   - The only last-bus time for Jeju is the official timetable's last
//     departure from the route's STARTING stop, per route number and direction
//     (`GET /v1/night-guard`). No table gives a time at the rider's stop, and
//     only a versioned, ordered stop span can prove that a departure fits.
// So this file never says when a bus reaches a stop. It says when the table's
// last trip leaves its origin, which table that is, and whether the table
// claims today at all. A warning is scheduled only from a table that does.

/// The rider's home: one catalog place, by name. Kept on the phone only.
public struct SavedHome: Codable, Hashable, Sendable {
    public let placeName: String
    public let savedAt: Date

    public init(placeName: String, savedAt: Date) {
        self.placeName = placeName
        self.savedAt = savedAt
    }
}

/// What the timetable says about the last bus of one route home.
public struct HomeLastBus: Hashable, Sendable, Identifiable {
    public var id: String { routeNo }

    /// One direction's last scheduled departure from its starting stop.
    public struct Departure: Hashable, Sendable {
        public let direction: String
        /// As published, `HH:MM`; 24:00 and later is the next day.
        public let table: String
        /// The stop the time is measured at (the trip's start, or a named timepoint).
        public let at: String
        public let date: Date
        public let to: String?

        public init(direction: String, table: String, at: String, date: Date, to: String? = nil) {
            self.to = to
            self.direction = direction
            self.table = table
            self.at = at
            self.date = date
        }
    }

    public enum Advice: Hashable, Sendable {
        /// The table claims today and its last departure is still ahead.
        case scheduled(Departure)
        /// The table claims today and its last departure time has passed. The
        /// bus may be late or still on its way: this is not "no more buses".
        case departureTimePassed(Departure)
        /// A table exists but does not claim today (no day type, uncertain day,
        /// conditional trips): its time is a dated fact, and nothing is warned.
        case tableOnly
        /// No usable table for this route number.
        case unknown
    }

    public let routeNo: String
    public let advice: Advice
    /// True when several directions could be this trip and the earliest last
    /// departure among them was taken. The screen says so.
    public let directionAmbiguous: Bool
    /// The official files' download date, for the "기준일" line.
    public let asOf: String?
    public var published: Departure? = nil

    public init(routeNo: String, advice: Advice, directionAmbiguous: Bool, asOf: String?) {
        self.routeNo = routeNo
        self.advice = advice
        self.directionAmbiguous = directionAmbiguous
        self.asOf = asOf
    }
}

public enum HomeReturn {
    /// Minutes before the last departure at which the rider is warned.
    /// `ASSUMED` default; the rider can change it.
    public static let defaultLeadMinutes = 30
    public static let leadMinuteChoices = [15, 30, 45, 60]

    public struct Path: Sendable {
        public let routeID: String
        public let board, home: Int
        public init(routeID: String, board: Int, home: Int) {
            self.routeID = routeID
            self.board = board
            self.home = home
        }
    }

    /// A route number alone is insufficient. Keep the boarding and alighting
    /// positions on the same variant, indexed against the server's catalog.
    public static func lastBus(routeNo: String, paths: [Path], version: String?, view: TransitAPINightGuard?, now: Date) -> HomeLastBus {
        func result(_ advice: HomeLastBus.Advice) -> HomeLastBus {
            HomeLastBus(routeNo: routeNo, advice: advice, directionAmbiguous: false, asOf: view?.asOf)
        }
        guard let view, let version, !version.isEmpty, view.routeNo == routeNo, view.label == "OFFICIAL_DATED",
              view.validUntil != nil, let today = NightGuardInstant.parse(view.localDate + "T00:00:00+09:00"),
              today <= now, now < today.addingTimeInterval(86400),
              ["fresh","aging"].contains(view.freshness), view.isCurrent(at: now) else { return result(.unknown) }
        var departures: [Departure] = []
        var published: [Departure] = []
        for entry in view.entries {
            guard !entry.claimsOperating, let last = entry.last, last.catalogVersion == version,
                  let spans = last.spans, let midnight = NightGuardInstant.parse(entry.serviceDate + "T00:00:00+09:00"),
                  !view.entries.contains(where: { $0.direction == entry.direction && $0.serviceDate == entry.serviceDate && $0.evidence == "CONFLICTED" })
            else { continue }
            for span in spans where paths.contains(where: {
                $0.routeID == span.routeId && $0.board < $0.home && span.board <= $0.board && $0.home <= span.alight
            }) {
                let fields = span.time.split(separator: ":", omittingEmptySubsequences: false)
                guard fields.count == 2, (1...2).contains(fields[0].count), fields[1].count == 2,
                      fields.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { continue }
                let parts = fields.compactMap { Int($0) }
                guard parts.count == 2, (0..<30).contains(parts[0]), (0..<60).contains(parts[1]) else { continue }
                guard midnight == today || (midnight == today.addingTimeInterval(-86400) && parts[0] >= 24) else { continue }
                let date = midnight.addingTimeInterval(Double(parts[0] * 60 + parts[1]) * 60)
                let departure = Departure(direction: entry.direction, table: span.time, at: span.from, date: date, to: span.to)
                if entry.evidence == "OFFICIAL_DATED",
                   ["scheduled_departures_remain","before_first_departure","last_scheduled_departed"].contains(entry.status) {
                    departures.append(departure)
                } else if entry.status == "unknown", entry.evidence == "UNKNOWN",
                          entry.serviceDate == view.localDate, entry.reasons.contains("day_type_unstated"),
                          entry.reasons.allSatisfy({ ["measured_from_trip_start", "day_type_unstated"].contains($0) }) {
                    published.append(departure)
                }
            }
        }
        if departures.isEmpty, let last = published.max(by: { $0.date < $1.date }) {
            var row = result(.tableOnly)
            row.published = last
            return row
        }
        let overnight = departures.filter { $0.date > now && TimetableClock.display($0.table).nextDay }
        guard let last = (overnight.isEmpty ? departures : overnight).max(by: { $0.date < $1.date }) else { return result(.unknown) }
        return result(last.date > now ? .scheduled(last) : .departureTimePassed(last))
    }

    /// The last-bus reading for one route number toward `terminus`.
    ///
    /// Directions are told apart only by name: an entry fits when the last
    /// place in its direction string names the trip's terminus. Exactly one
    /// fitting entry is used. Otherwise every answerable entry is a candidate
    /// and the earliest last departure is taken, which can only warn early.
    public static func lastBus(routeNo: String, terminus: String?, view: TransitAPINightGuard?, now: Date) -> HomeLastBus {
        // Only legacy payloads have no reach metadata. Once the server can
        // describe a short turn, require the path-aware overload above.
        guard let view, !view.entries.contains(where: { $0.last?.reach != nil || $0.last?.spans != nil }),
              view.label == "OFFICIAL_DATED", view.isCurrent(at: now),
              let evaluatedAt = NightGuardInstant.parse(view.evaluatedAt)
        else {
            return HomeLastBus(routeNo: routeNo, advice: .unknown, directionAmbiguous: false, asOf: view?.asOf)
        }
        let official = view.entries.filter { $0.evidence == "OFFICIAL_DATED" && !$0.claimsOperating }
        guard !official.isEmpty else {
            return HomeLastBus(routeNo: routeNo, advice: .unknown, directionAmbiguous: false, asOf: view.asOf)
        }
        let fitting = terminus.map { name in official.filter { directionEnds($0.direction, at: name) } } ?? []
        let candidates = fitting.count == 1 ? fitting : official
        let ambiguous = candidates.count > 1

        // Only these statuses claim today. `uncertain` and `unknown` do not.
        let claiming = candidates.filter {
            ["scheduled_departures_remain", "before_first_departure", "last_scheduled_departed"].contains($0.status) && $0.last != nil
        }
        // One candidate that cannot answer for today makes the whole reading unanswerable:
        // it might be the rider's direction.
        guard claiming.count == candidates.count else {
            return HomeLastBus(routeNo: routeNo, advice: .tableOnly, directionAmbiguous: ambiguous, asOf: view.asOf)
        }
        let departures = claiming.compactMap { entry -> Departure? in
            guard let last = entry.last else { return nil }
            return Departure(
                direction: entry.direction, table: last.table, at: last.at,
                date: evaluatedAt.addingTimeInterval(TimeInterval(last.minutesFromNow) * 60)
            )
        }
        guard let earliest = departures.min(by: { $0.date != $1.date ? $0.date < $1.date : $0.direction < $1.direction }) else {
            return HomeLastBus(routeNo: routeNo, advice: .unknown, directionAmbiguous: ambiguous, asOf: view.asOf)
        }
        return HomeLastBus(
            routeNo: routeNo,
            advice: earliest.date > now ? .scheduled(earliest) : .departureTimePassed(earliest),
            directionAmbiguous: ambiguous, asOf: view.asOf
        )
    }

    typealias Departure = HomeLastBus.Departure

    /// The one row to warn and count down on: of the routes whose table claims
    /// today with a departure still ahead, the latest. That is the rider's last
    /// chance on paper; missing an earlier route's last bus still leaves this one.
    public static func lastChance(_ rows: [HomeLastBus]) -> HomeLastBus? {
        let candidates = rows.compactMap { row -> (row: HomeLastBus, departure: Departure)? in
            if case let .scheduled(departure) = row.advice { return (row, departure) }
            return nil
        }
        // Order by service day before comparing last departures on that day.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        func serviceDate(_ departure: Departure) -> Date {
            let offset = TimetableClock.display(departure.table).nextDay ? -86400.0 : 0
            return calendar.startOfDay(for: departure.date.addingTimeInterval(offset))
        }
        return candidates.sorted {
            let left = serviceDate($0.departure), right = serviceDate($1.departure)
            if left != right { return left < right }
            if $0.departure.date != $1.departure.date { return $0.departure.date > $1.departure.date }
            return $0.row.routeNo < $1.row.routeNo
        }.first?.row
    }

    /// When to warn: `leadMinutes` before the departure, or `nil` when that
    /// moment has passed or the row has nothing scheduled ahead.
    public static func warningDate(for row: HomeLastBus, leadMinutes: Int = defaultLeadMinutes, now: Date) -> Date? {
        guard case let .scheduled(departure) = row.advice, leadMinutes > 0 else { return nil }
        let at = departure.date.addingTimeInterval(-TimeInterval(leadMinutes) * 60)
        return at > now ? at : nil
    }

    /// Whether the last place named in a timetable direction ("A→B→C",
    /// "A↔B↔C") is `terminus`, compared as normalised stop names; either may
    /// carry a qualifier the other lacks ("수산(하귀)" and "수산").
    static func directionEnds(_ direction: String, at terminus: String) -> Bool {
        let separators = CharacterSet(charactersIn: "→↔⇒>~-")
        guard let last = direction.components(separatedBy: separators).last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return false }
        let end = StopNameMatcher.normalized(last)
        let name = StopNameMatcher.normalized(terminus)
        guard end.count >= 2, name.count >= 2 else { return false }
        return end == name || end.hasPrefix(name) || name.hasPrefix(end)
    }
}
