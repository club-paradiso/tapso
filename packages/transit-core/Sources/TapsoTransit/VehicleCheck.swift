import Foundation

/// A bus the rider may be about to board, as TAPSO proposes it.
///
/// A proposal never selects a vehicle. Automatic selection is withheld by the
/// matcher readiness gate, so the rider's tap is what confirms a bus.
public struct VehicleProposal: Codable, Hashable, Identifiable, Sendable {
    public var id: VehicleIdentifier { vehicleID }
    public let vehicleID: VehicleIdentifier
    /// Only the last digits of the plate, as painted on the bus.
    public let maskedPlate: String
    /// Stops between the bus and the boarding stop. `0` means at the stop.
    public let stopsAway: Int?
    /// Stops the bus has gone past the boarding stop (the server lists a bus
    /// one stop past it: it may still be standing there). `nil` when it has not.
    public let stopsPast: Int?

    public init(vehicleID: VehicleIdentifier, plate: String?, stopsAway: Int?, stopsPast: Int? = nil) {
        self.vehicleID = vehicleID
        self.maskedPlate = VehiclePlate.masked(plate ?? vehicleID.rawValue)
        self.stopsAway = stopsAway
        self.stopsPast = stopsAway == nil ? stopsPast : nil
    }

    /// Where the bus is, as the rider would say it. What a card leads with.
    public enum Position: Hashable, Sendable {
        case away(Int)
        case atStop
        case justPassed
        case unknown
    }

    public var position: Position {
        if let stopsAway { return stopsAway == 0 ? .atStop : .away(stopsAway) }
        if let stopsPast, stopsPast > 0 { return .justPassed }
        return .unknown
    }
}

public enum VehiclePlate {
    /// Keeps the last four digits and hides the rest: `제주70자1234` → `••1234`.
    public static func masked(_ plate: String) -> String {
        let digits = plate.filter(\.isNumber)
        guard digits.count >= 2 else { return "••••" }
        return "••" + String(digits.suffix(4))
    }
}

/// Where the pre-ride vehicle check stands.
public enum VehicleCheckStage: String, Codable, Hashable, Sendable, CaseIterable {
    /// Watching buses on the way to the boarding stop.
    case searching
    /// One bus fits; the rider confirms it.
    case proposed
    /// More than one bus fits; the rider picks the one they boarded.
    case similarBuses
    /// No suggestion is allowed (matcher readiness below confirmation-assisted,
    /// issue #80): the rider picks their bus from where the buses are, however
    /// many there are. Nothing is presented as the likely one.
    case choose
    /// No bus fits yet. Still watching.
    case notFoundYet
    /// The rider confirmed a bus. The ride can start.
    case confirmed
}

public struct VehicleCheck: Hashable, Sendable {
    public let stage: VehicleCheckStage
    public let proposals: [VehicleProposal]

    /// Decides the stage from what the rider could board.
    ///
    /// Two or more proposals are always a question for the rider, never a pick,
    /// however they are ordered. Without `suggestionsAllowed` one proposal is a
    /// question too (`choose`), and the order is the given one.
    public static func evaluate(
        proposals: [VehicleProposal],
        hasSearched: Bool,
        confirmed: VehicleIdentifier? = nil,
        suggestionsAllowed: Bool = true
    ) -> VehicleCheck {
        if let confirmed, proposals.contains(where: { $0.vehicleID == confirmed }) {
            return VehicleCheck(stage: .confirmed, proposals: proposals.filter { $0.vehicleID == confirmed })
        }
        if !suggestionsAllowed, !proposals.isEmpty {
            return VehicleCheck(stage: .choose, proposals: proposals)
        }
        switch proposals.count {
        case 0:
            return VehicleCheck(stage: hasSearched ? .notFoundYet : .searching, proposals: [])
        case 1:
            return VehicleCheck(stage: .proposed, proposals: proposals)
        default:
            let ordered = proposals.sorted { ($0.stopsAway ?? .max) < ($1.stopsAway ?? .max) }
            return VehicleCheck(stage: .similarBuses, proposals: ordered)
        }
    }

    /// The same check with its cards kept where the rider last saw them: buses
    /// still listed keep their place (with their new position), new buses go to
    /// the end, gone ones leave. A list that re-sorts every read moves a card
    /// from under the rider's finger (UX audit U-12). Only where the rider picks
    /// from a list; a confirmed or single proposed bus is returned as it is.
    public func keepingOrder(of previous: VehicleCheck) -> VehicleCheck {
        guard stage == .choose || stage == .similarBuses,
              previous.stage == .choose || previous.stage == .similarBuses
        else { return self }
        let byID = Dictionary(proposals.map { ($0.vehicleID, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = previous.proposals.compactMap { byID[$0.vehicleID] }
        let keptIDs = Set(kept.map(\.vehicleID))
        return VehicleCheck(stage: stage, proposals: kept + proposals.filter { !keptIDs.contains($0.vehicleID) })
    }

    /// Whether the plate is what tells this bus from another on the list: two
    /// cards with the same position. Otherwise the position alone identifies it.
    public func plateDistinguishes(_ proposal: VehicleProposal) -> Bool {
        proposals.contains { $0.vehicleID != proposal.vehicleID && $0.position == proposal.position }
    }

    public var headlineKey: String { "check.\(stage.rawValue).headline" }
    public var detailKey: String { "check.\(stage.rawValue).detail" }

    public static var allCopyKeys: [String] {
        [VehicleCheckStage.searching, .proposed, .similarBuses, .choose, .notFoundYet, .confirmed].flatMap {
            ["check.\($0.rawValue).headline", "check.\($0.rawValue).detail"]
        }
    }
}
