import Foundation

// How much silence a ride tolerates before it says so.
//
// Found on a device, 2026-12-02: on a moving bus the ride kept flipping to
// "연결 끊김" and "위치가 늦어요". Two rules reacted to a single event:
//   - one failed request of the offline class (a dropped connection during a
//     cell handover) drew the ride as offline at once;
//   - a count was "fresh" for 30 s while reads are 15 s apart and a request may
//     take 20 s, so one slow or failed read aged it.
// Nothing here makes old data look new: the count still ages on the wall
// clock, and after `agingThrough` it is stale whatever the network says.

public enum RideConnectionPolicy {
    /// A confirmed ride's count is current for 45 s after its evidence.
    /// `ASSUMED`: the far cadence (15 s) twice, plus one retry's backoff (4–5 s)
    /// and an answer. One missed read stays inside it; two do not. The server
    /// keeps its own bounds (30 s provider grace, 90 s observation age).
    public static let freshness = FreshnessPolicy(freshThrough: 45, agingThrough: 120)

    /// Offline-class failures in a row before the ride says "연결 끊김" while
    /// the system still reports a usable network path.
    public static let offlineFailuresBeforeNotice = 2

    /// Whether the ride is drawn as offline.
    /// - Parameters:
    ///   - consecutiveOfflineFailures: reads in a row that failed with no
    ///     connection, this one included; reset by any answer from the server.
    ///   - pathUnsatisfied: the system reports no usable network path. With
    ///     that, the first failure is enough: the phone itself says it is off.
    public static func showsOffline(consecutiveOfflineFailures: Int, pathUnsatisfied: Bool) -> Bool {
        guard consecutiveOfflineFailures > 0 else { return false }
        return pathUnsatisfied || consecutiveOfflineFailures >= offlineFailuresBeforeNotice
    }

    /// The vehicle check keeps its list through a passing failure for this long
    /// after the last good read (10 s cadence: two missed reads and a retry).
    /// Past it the list is withdrawn, so a rider never confirms from an old one.
    public static let vehicleListGraceSeconds: TimeInterval = 30

    public static func keepsVehicleList(lastReadAt: Date?, now: Date, failureIsTransient: Bool) -> Bool {
        guard failureIsTransient, let lastReadAt else { return false }
        let age = now.timeIntervalSince(lastReadAt)
        return age >= 0 && age <= vehicleListGraceSeconds
    }
}
