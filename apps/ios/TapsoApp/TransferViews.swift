import SwiftUI
import TapsoTransit

// Rides with one change (`TransferSearch.swift`): shown when no single bus runs from where
// the rider boards to where they get off. The screen states what the plan is made of (the
// road the buses ride) and what it leaves out (timetables and waiting).

struct TransferTripsView: View {
    @Bindable var model: TapsoAppModel
    let placeName: String
    let boardingName: String

    var body: some View {
        ScrollView {
            TransferTripsContent(
                boardingName: boardingName,
                placeName: placeName,
                search: model.transferSearch,
                onChoose: { trip in Task { await model.chooseTransfer(trip, placeName: placeName) } }
            )
        }
        .background(TapsoColor.backgroundPrimary)
        .navigationTitle(Text("transfer.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TransferTripsContent: View {
    let boardingName: String
    let placeName: String
    let search: TransferSearch
    let onChoose: (TransferTrip) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            TapsoCard {
                StopPair(boarding: boardingName, destination: placeName)
            }
            switch search {
            case .searching:
                HStack(spacing: TapsoSpace.sm) {
                    ProgressView()
                    Text("transfer.searching")
                        .font(.tapso(.subheadline))
                        .foregroundStyle(TapsoColor.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
            case let .found(trips) where trips.isEmpty:
                NoticeCard(systemImage: "arrow.triangle.swap", title: "transfer.empty.title", message: "transfer.empty.body", tint: TapsoColor.textTertiary)
            case let .found(trips):
                QuestionTitle("transfer.question")
                Label("transfer.order", systemImage: "arrow.up.arrow.down")
                    .font(.tapso(.footnote, .semibold))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: TapsoSpace.sm) {
                    ForEach(trips) { trip in
                        Button { onChoose(trip) } label: { card(trip) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("transfer-\(trip.first.route.routeNo)-\(trip.second.route.routeNo)")
                    }
                }
                Label("transfer.note", systemImage: "info.circle")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ trip: TransferTrip) -> some View {
        HStack(alignment: .center, spacing: TapsoSpace.sm) {
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                HStack(spacing: TapsoSpace.xs) {
                    RouteBadge(number: trip.first.route.routeNo)
                    Image(systemName: "arrow.forward")
                        .font(.tapso(.footnote, .bold))
                        .foregroundStyle(TapsoColor.textTertiary)
                        .accessibilityHidden(true)
                    RouteBadge(number: trip.second.route.routeNo)
                }
                Text(String(format: RideText.string("transfer.at"), trip.transferName))
                    .font(.tapso(.body, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.total(trip))
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.leg(trip.first) + "\n" + Self.leg(trip.second))
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let walk = trip.walkMeters, walk >= Self.walkWorthSaying {
                    Text(String(format: RideText.string("transfer.walk"), RideText.distance(walk)))
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textSecondary)
                }
            }
            .multilineTextAlignment(.leading)
            // The column takes the card's width: left to its ideal size it wrapped to the badges' width.
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.tapso(.footnote, .bold))
                .foregroundStyle(TapsoColor.textTertiary)
        }
        .padding(TapsoSpace.md)
        .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Crossing to the pole on the other side is worth a line; standing at the same pole is not.
    static let walkWorthSaying = 30

    static func total(_ trip: TransferTrip) -> String {
        if let meters = trip.rideMeters {
            return String(format: RideText.string("transfer.total"), trip.stopCount, RideText.distance(meters))
        }
        return String(format: RideText.string("transfer.totalStops"), trip.stopCount)
    }

    /// "202번 · 합성환승A 방면 · 12정거장": which bus, which way, how long.
    static func leg(_ leg: TripOption) -> String {
        String(format: RideText.string("transfer.leg"), leg.route.routeNo, leg.terminus, leg.stopCount)
    }
}

/// After the first bus of a journey with one change: the way on.
struct TransferContinueCard: View {
    let transfer: PendingTransfer
    let onContinue: () -> Void

    var body: some View {
        TapsoCard {
            VStack(alignment: .leading, spacing: TapsoSpace.sm) {
                Label("end.transfer.title", systemImage: "arrow.triangle.swap")
                    .font(.tapso(.headline))
                    .foregroundStyle(TapsoColor.textPrimary)
                Text(String(format: RideText.string("end.transfer.body"), transfer.destinationName, transfer.secondRouteNumber))
                    .font(.tapso(.subheadline))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("end.transfer.action", action: onContinue)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("transfer-continue")
            }
        }
    }
}
