import Foundation

// Where the confirmed bus is between two stop counts.
//
// The server reads it off the bus's GPS point and the two stops' coordinates
// (`services/api/src/segmentPosition.ts`, `progress.towardNextStop`): an
// observation at the moment the server received the reading, in tenths, never
// past 0.9. This file decides when a screen may draw it.
//
// It only places the marker. The count, the moment, every alert and every word
// stay with the provider's stop order: a bus drawn 90 % of the way to the next
// stop still has the same number of stops left until the provider says otherwise.

public struct RideBetweenStops: Codable, Hashable, Sendable {
    /// The provider stop order the share was measured from.
    public let stopSequence: Int
    /// 0…0.9 of the way to the next stop.
    public let share: Double

    public init(stopSequence: Int, share: Double) {
        self.stopSequence = stopSequence
        self.share = share
    }

    public static let maxShare = 0.9

    /// The placement after a new answer.
    ///
    /// Only the provider's own stop order qualifies: a retained reading is old, and a
    /// stop snapped from GPS says nothing about which side of it the bus is on. Within
    /// one stop the share never goes back: GPS scatter of a few metres must not walk
    /// the marker backwards. A new stop starts from what the new reading says.
    public static func after(_ progress: JourneySessionSnapshot.Progress?, previous: RideBetweenStops?) -> RideBetweenStops? {
        guard let progress, progress.source == "provider_stop_sequence", progress.remainingStops > 0 else { return nil }
        guard let raw = progress.towardNextStop, raw.isFinite, raw >= 0 else {
            // No share on this answer: keep what this stop already showed, never a share from another stop.
            return previous?.stopSequence == progress.currentStopSequence ? previous : nil
        }
        let share = min(raw, maxShare)
        if let previous, previous.stopSequence == progress.currentStopSequence {
            return RideBetweenStops(stopSequence: progress.currentStopSequence, share: max(previous.share, share))
        }
        return RideBetweenStops(stopSequence: progress.currentStopSequence, share: share)
    }

    /// The share a surface may draw: only beside a live count of the rider's own ride.
    /// Waiting for the bus, an estimate, an aged or hidden count and every non-riding
    /// moment draw the marker exactly on its stop.
    public static func drawable(_ share: Double?, guidance: RideGuidance, remaining: Int) -> Double {
        guard let share, share.isFinite, share > 0, remaining > 0,
              guidance.count == .live, !guidance.isEstimated, !guidance.isWaiting,
              [.riding, .prepare, .nextStop].contains(guidance.moment) else { return 0 }
        return min(share, maxShare)
    }

    /// The rail position (0 at boarding, 1 at the destination) for a count and a share
    /// toward the next stop. An unknown count (`-1`) is no progress at all.
    public static func railProgress(remaining: Int, total: Int, towardNext: Double = 0) -> Double {
        guard remaining >= 0 else { return 0 }
        let total = max(1, total)
        let left = Double(min(max(remaining, 0), total))
        let toward = left > 0 ? min(max(towardNext, 0), maxShare) : 0
        return min(1, max(0, 1 - (left - toward) / Double(total)))
    }
}
