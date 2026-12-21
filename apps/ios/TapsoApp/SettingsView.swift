import ActivityKit
import CoreLocation
import SwiftUI
import TapsoTransit
import UserNotifications

/// Settings and information (`TAPSO_V6_CLARITY.md`, A3). Before V6 the app had no place to
/// tidy favourites, see whether notifications or Live Activities are allowed, or read where
/// the data comes from; the version was only in the Debug demo panel. Everything here is
/// either kept on the phone or read from iOS; nothing is sent anywhere.
struct SettingsView: View {
    @Bindable var model: TapsoAppModel
    @State private var permissions = PermissionSnapshot()
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            favoritesSection
            homeSection
            permissionsSection
            Section {
                Button { model.openAutoStartGuide(fromSettings: true) } label: {
                    Label("settings.automation", systemImage: "wand.and.stars")
                }
                .accessibilityIdentifier("settings-auto-start")
                if TapsoBuild.showsFieldTools {
                    Button { model.isFeedbackPresented = true } label: {
                        Label("feedback.entry", systemImage: "exclamationmark.bubble")
                    }
                }
            }
            aboutSection
        }
        .tint(TapsoColor.decorative)
        .navigationTitle(Text("settings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) { permissions = await PermissionSnapshot.read() }
    }

    private var favoritesSection: some View {
        Section {
            if model.library.favorites.isEmpty {
                Text("settings.favorites.empty")
                    .font(.tapso(.subheadline))
                    .foregroundStyle(TapsoColor.textSecondary)
            } else {
                ForEach(model.library.favorites) { journey in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: journey.destinationStopName)
                            .font(.tapso(.body, .semibold))
                        Text(verbatim: String(format: RideText.string("settings.favorites.row"), journey.routeNumber, journey.boardingStopName))
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textSecondary)
                    }
                    .swipeActions {
                        Button(role: .destructive) { model.toggleFavorite(journey) } label: {
                            Label("settings.favorites.remove", systemImage: "star.slash")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: Text("settings.favorites.remove")) { model.toggleFavorite(journey) }
                }
            }
        } header: {
            Text("settings.favorites")
        }
    }

    private var homeSection: some View {
        Section {
            if let home = model.home {
                LabeledContent {
                    Button("home.place.change") { model.openHomeSetup() }
                } label: {
                    Text(verbatim: home.placeName)
                }
                Button("home.place.remove", role: .destructive) {
                    Task { await model.removeHome() }
                }
            } else {
                Button("home.place.add.title") { model.openHomeSetup() }
            }
        } header: {
            Text("settings.home")
        }
    }

    private var permissionsSection: some View {
        Section {
            LabeledContent("settings.permission.notifications") { Text(permissions.notifications) }
            LabeledContent("settings.permission.location") { Text(permissions.location) }
            LabeledContent("settings.permission.liveActivities") { Text(permissions.liveActivities) }
            Button("settings.openSystem") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } header: {
            Text("settings.permissions")
        } footer: {
            Text("home.privacy")
        }
    }

    private var aboutSection: some View {
        Section {
            VStack(alignment: .leading, spacing: TapsoSpace.xxs) {
                Text("settings.sources.title").font(.tapso(.subheadline, .semibold))
                Text("settings.sources.body")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
            }
            VStack(alignment: .leading, spacing: TapsoSpace.xxs) {
                Text("settings.font.title").font(.tapso(.subheadline, .semibold))
                Text("settings.font.body")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
            }
            LabeledContent("settings.version") {
                Text(verbatim: TapsoBuild.identity().version + " (" + TapsoBuild.identity().build + ")")
            }
        } header: {
            Text("settings.about")
        }
    }
}

/// What iOS currently allows, in words. Read when Settings opens and when the rider comes
/// back from the Settings app.
struct PermissionSnapshot: Equatable {
    var notifications = ""
    var location = ""
    var liveActivities = ""

    @MainActor
    static func read() async -> PermissionSnapshot {
        let notificationStatus = await notificationAuthorizationStatus()
        return PermissionSnapshot(
            notifications: RideText.string(notificationKey(notificationStatus)),
            location: RideText.string(locationKey(CLLocationManager().authorizationStatus)),
            liveActivities: RideText.string(ActivityAuthorizationInfo().areActivitiesEnabled ? "settings.status.on" : "settings.status.off")
        )
    }

    /// `UNNotificationSettings` is not Sendable, so it must not cross into the main actor under
    /// Swift 6. Only the authorization status (a Sendable enum) leaves the completion handler.
    private static func notificationAuthorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    static func notificationKey(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "settings.status.notAsked"
        case .denied: "settings.status.off"
        default: "settings.status.on"
        }
    }

    static func locationKey(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "settings.status.notAsked"
        case .authorizedAlways: "settings.status.always"
        case .authorizedWhenInUse: "settings.status.whileUsing"
        default: "settings.status.off"
        }
    }
}
