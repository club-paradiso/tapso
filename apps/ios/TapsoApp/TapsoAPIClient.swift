import Foundation
import Security
import TapsoTransit

/// TAPSO's one network client.
///
/// It talks only to TAPSO's own transit API — never to the government feed,
/// whose credential stays on the server — and it only carries what the server
/// decided: route variants, stop lists, and journey sessions in which a bus is
/// selected by the rider's confirmation (`docs/PRODUCTION_TRANSIT_API.md`).
/// Nothing it returns reaches the demo-only `VehicleMatchingEngine`;
/// `services/api/test/crossLanguageAuthority.test.ts` keeps every network API
/// in this file and keeps the Swift matcher's types out of it.
struct TapsoAPIClient: Sendable {
    /// The canonical production API. Public by design; it holds no secret.
    static let productionBaseURL = URL(string: "https://tapso-api.vercel.app")!
    /// Jeju, as TAGO numbers it (`GET /v1/cities`).
    static let jejuCityCode = "39"
    /// The server retries a slow feed once within its own 8-second deadline per try.
    static let requestTimeout: TimeInterval = 20

    let baseURL: URL
    let session: URLSession
    let credentials: any RiderCredentialStore

    init(baseURL: URL = TapsoAPIClient.productionBaseURL, session: URLSession = .shared,
         credentials: any RiderCredentialStore = KeychainRiderCredentials()) {
        self.baseURL = baseURL
        self.session = session
        self.credentials = credentials
    }

    // MARK: Reads

    /// Every official variant of a route number: one per direction and branch.
    func routes(number: String, cityCode: String = TapsoAPIClient.jejuCityCode) async throws -> [TransitAPIRoute] {
        let request = makeRequest(path: "/v1/routes", query: [("cityCode", cityCode), ("routeNo", number)])
        return try await send(request, as: TransitAPIRouteList.self).items
    }

    /// The ordered stops of one variant.
    func stops(routeID: String, cityCode: String = TapsoAPIClient.jejuCityCode) async throws -> TransitAPIStopList {
        let request = makeRequest(path: "/v1/stops", query: [("routeId", routeID), ("cityCode", cityCode)])
        return try await send(request, as: TransitAPIStopList.self)
    }

    /// Where a variant's buses are now, as stop sequences (`nil` when the
    /// provider did not place one). For the saved-stop nudge (`AUTO_START.md`,
    /// M3): the request carries the route and city only, never a position.
    func vehicleStopSequences(routeID: String, cityCode: String = TapsoAPIClient.jejuCityCode) async throws -> [Int?] {
        let request = makeRequest(path: "/v1/vehicles", query: [("routeId", routeID), ("cityCode", cityCode)])
        return try await send(request, as: VehicleSnapshot.self).items.map(\.stopSequence)
    }

    /// The provider's arrival estimates for one stop (`GET /v1/arrivals`). The request carries
    /// the stop and city only. Each row is an estimate, never an observed bus (`ArrivalEstimate.swift`).
    func arrivals(stopID: String, cityCode: String = TapsoAPIClient.jejuCityCode) async throws -> TransitAPIArrivalList {
        let request = makeRequest(path: "/v1/arrivals", query: [("stopId", stopID), ("cityCode", cityCode)])
        return try await send(request, as: TransitAPIArrivalList.self)
    }

    private struct VehicleSnapshot: Decodable {
        let items: [Item]
        struct Item: Decodable { let stopSequence: Int? }
    }

    /// One variant's published service day: first and last departure from its starting stop, and headways.
    func routeInfo(routeID: String, cityCode: String = TapsoAPIClient.jejuCityCode) async throws -> TransitAPIRouteServiceHours {
        let request = makeRequest(path: "/v1/route-info", query: [("routeId", routeID), ("cityCode", cityCode)])
        return try await send(request, as: TransitAPIRouteInfo.self).item
    }

    // MARK: Catalog and timetables (reviewed files the server serves as-is)

    enum CatalogFetch: Sendable {
        /// The copy the app holds is current.
        case notModified
        /// A newer catalog: its bytes, and the tag to send next time.
        case updated(Data, etag: String?)
    }

    /// The canonical Jeju catalog, unless the copy the app holds (`etag`) is still current.
    func catalog(ifNoneMatch etag: String?) async throws -> CatalogFetch {
        var request = makeRequest(path: "/v1/catalog")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 304 { return .notModified }
        try check(data, response)
        return .updated(data, etag: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
    }

    /// A route number's official timetables, read by the server for today in Korea.
    func timetable(routeNumber: String) async throws -> TransitAPITimetable {
        let request = makeRequest(path: "/v1/timetables", query: [("routeNo", routeNumber)])
        return try await send(request, as: TransitAPITimetableResponse.self).item
    }

    /// What the official timetable says about the rest of tonight (`GET /v1/night-guard`), read by
    /// the server for this instant. Schedule only: never a claim that a bus is running.
    func nightGuard(routeNumber: String) async throws -> TransitAPINightGuard {
        let request = makeRequest(path: "/v1/night-guard", query: [("routeNo", routeNumber)])
        return try await send(request, as: TransitAPINightGuardResponse.self).item
    }

    // MARK: Places

    /// One place or address the server's Kakao Local lookup found, inside Jeju.
    struct Place: Decodable, Sendable {
        let name: String
        let address: String?
        let lat: Double
        let lng: Double
    }

    private struct PlacesResponse: Decodable {
        let items: [Place]
    }

    /// Places and addresses for a query, through TAPSO's server (the Kakao key never
    /// reaches the phone). A deployment without the key answers 503, and the caller
    /// falls back to Apple Maps. Shorter deadline than transit reads: it is typed live.
    func places(query: String) async throws -> [Place] {
        var request = makeRequest(path: "/v1/places", query: [("q", query)])
        request.timeoutInterval = 6
        return try await send(request, as: PlacesResponse.self).items
    }

    // MARK: Beta feedback

    /// Sends a tester's report. Returns only once the server answered 2xx with a decodable
    /// receipt (the API answers 201); every other outcome throws, so the app never says "sent" for a report that was not kept.
    func sendFeedback(_ report: FeedbackReport) async throws -> FeedbackReceipt {
        var request = try makeRequest(path: "/v1/feedback", method: "POST", body: report)
        request.timeoutInterval = 15
        return try await send(request, as: FeedbackReceipt.self)
    }

    // MARK: Journey sessions

    /// Starts a session for a rider waiting at the boarding stop.
    func createSession(
        routeID: String,
        cityCode: String,
        boardingSequence: Int,
        destinationSequence: Int,
        language: JourneyLanguage = .current
    ) async throws -> JourneySessionSnapshot {
        let body = SessionRequest(
            routeId: routeID,
            cityCode: cityCode,
            boardingStopSequence: boardingSequence,
            destinationStopSequence: destinationSequence,
            riderState: "waiting_at_stop",
            language: language.rawValue
        )
        var request = try makeRequest(path: "/v1/sessions", method: "POST", body: body)
        request.setValue("bearer-v1", forHTTPHeaderField: "X-Tapso-Session-Auth")
        let (data, response) = try await perform(request)
        try check(data, response)
        struct Issuance: Decodable { let sessionToken: String? }
        guard let ride = try? JSONDecoder().decode(JourneySessionSnapshot.self, from: data),
              let issuance = try? JSONDecoder().decode(Issuance.self, from: data) else {
            throw TransitAPIFailure.unexpectedResponse
        }
        if ride.id.hasPrefix("r2_") {
            guard let token = issuance.sessionToken, token.utf8.count == 64,
                  token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw TransitAPIFailure.unexpectedResponse
            }
            do {
                try credentials.save(token, id: ride.id, origin: baseURL.absoluteString)
            } catch {
                var cleanup = makeRequest(path: "/v1/sessions/\(escaped(ride.id))", method: "DELETE")
                cleanup.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                _ = try? await perform(cleanup)
                throw error
            }
        } else if issuance.sessionToken != nil {
            throw TransitAPIFailure.unexpectedResponse
        }
        return ride
    }

    /// Reads the session; the server polls the bus feed for it.
    func session(id: String) async throws -> JourneySessionSnapshot {
        try await send(authorized(makeRequest(path: "/v1/sessions/\(escaped(id))"), id: id), as: JourneySessionSnapshot.self)
    }

    /// The rider's tap: this is what selects a bus.
    func confirm(sessionID: String, vehicleID: String) async throws -> JourneySessionSnapshot {
        let request = try makeRequest(
            path: "/v1/sessions/\(escaped(sessionID))/confirm",
            method: "POST",
            body: ConfirmRequest(vehicleId: vehicleID)
        )
        return try await send(authorized(request, id: sessionID), as: JourneySessionSnapshot.self)
    }

    /// Ends the ride on the server, so it stops costing a feed read.
    func endSession(id: String) async throws {
        let (data, response) = try await perform(authorized(makeRequest(path: "/v1/sessions/\(escaped(id))", method: "DELETE"), id: id))
        try check(data, response)
        if id.hasPrefix("r2_") { credentials.remove(id: id, origin: baseURL.absoluteString) }
    }

    // MARK: Live Activity push (`docs/exec-plans/LIVE_ACTIVITY_PUSH.md`)

    /// A ride resolves both fail-closed rollout switches from one bounded read.
    func rideCapabilities() async -> (push: Bool, hybrid: Bool) {
        var request = makeRequest(path: "/health")
        request.timeoutInterval = 4
        let health = try? await send(request, as: HealthResponse.self)
        return (health?.liveActivityPush?.enabled == true, health?.hybridTracking?.enabled == true)
    }

    func liveActivityPushEnabled() async -> Bool { await rideCapabilities().push }
    func hybridTrackingEnabled() async -> Bool { await rideCapabilities().hybrid }

    /// Hands the ride's Live Activity push token to the server, which is the only side that pushes.
    /// A rotated token is registered the same way and replaces the old one.
    func registerLiveActivityToken(sessionID: String, token: Data) async throws {
        let request = try makeRequest(
            path: "/v1/sessions/\(escaped(sessionID))/live-activity",
            method: "PUT",
            body: PushTokenRequest(pushToken: token.map { String(format: "%02x", $0) }.joined())
        )
        let (data, response) = try await perform(authorized(request, id: sessionID))
        try check(data, response)
    }

    private func authorized(_ request: URLRequest, id: String) throws -> URLRequest {
        guard id.hasPrefix("r2_") else { return request }
        var request = request
        let token = try credentials.load(id: id, origin: baseURL.absoluteString)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Private

    private struct HealthResponse: Decodable {
        struct LiveActivityPush: Decodable {
            let enabled: Bool
        }

        struct HybridTracking: Decodable {
            let enabled: Bool
        }

        let liveActivityPush: LiveActivityPush?
        let hybridTracking: HybridTracking?
    }

    private struct PushTokenRequest: Encodable {
        let pushToken: String
    }

    private struct SessionRequest: Encodable {
        let routeId: String
        let cityCode: String
        let boardingStopSequence: Int
        let destinationStopSequence: Int
        let riderState: String
        /// The journey language for server-sent alerts (`JourneyLanguage`); nothing else about the rider.
        let language: String
    }

    private struct ConfirmRequest: Encodable {
        let vehicleId: String
    }

    private func makeRequest(path: String, method: String = "GET", query: [(String, String)] = []) -> URLRequest {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.percentEncodedPath = path
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        var request = URLRequest(url: components.url ?? baseURL, timeoutInterval: Self.requestTimeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    private func makeRequest(path: String, method: String, body: some Encodable) throws -> URLRequest {
        var request = makeRequest(path: path, method: method)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw TransitAPIFailure.rejected
        }
        return request
    }

    private func escaped(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? segment
    }

    private func send<Value: Decodable>(_ request: URLRequest, as type: Value.Type) async throws -> Value {
        let (data, response) = try await perform(request)
        try check(data, response)
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw TransitAPIFailure.unexpectedResponse
        }
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw TransitAPIFailure.classify(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TransitAPIFailure.server
        }
    }

    private func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw TransitAPIFailure.unexpectedResponse }
        guard !(200..<300).contains(http.statusCode) else { return }
        let body = try? JSONDecoder().decode(TransitAPIErrorBody.self, from: data)
        let failure = TransitAPIFailure.classify(status: http.statusCode, code: body?.error)
        if http.url?.path.contains("/v1/sessions") == true, [429, 503, 504].contains(http.statusCode),
           let seconds = RideReadScheduler.retryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: Date()) {
            throw TransitRetryHint(failure: failure, seconds: seconds)
        }
        throw failure
    }
}


protocol RiderCredentialStore: Sendable {
    func save(_ token: String, id: String, origin: String) throws
    func load(id: String, origin: String) throws -> String
    func remove(id: String, origin: String)
}

struct KeychainRiderCredentials: RiderCredentialStore {
    private func service(_ origin: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.lucanomics.tapso.rider." + origin]
    }

    private func item(_ id: String, _ origin: String) -> [String: Any] {
        var query = service(origin)
        query[kSecAttrAccount as String] = id
        return query
    }

    func save(_ token: String, id: String, origin: String) throws {
        // Clean abandoned credentials on the next issuance. The server TTL is four hours.
        var list = service(origin)
        list[kSecReturnAttributes as String] = true
        list[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        if SecItemCopyMatching(list as CFDictionary, &result) == errSecSuccess {
            for attributes in result as? [[String: Any]] ?? [] {
                if let created = attributes[kSecAttrCreationDate as String] as? Date,
                   created.timeIntervalSinceNow < -86400,
                   let account = attributes[kSecAttrAccount as String] as? String {
                    remove(id: account, origin: origin)
                }
            }
        }
        var entry = item(id, origin)
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        entry[kSecValueData as String] = Data(token.utf8)
        guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw TransitAPIFailure.rejected }
    }

    func load(id: String, origin: String) throws -> String {
        var query = item(id, origin)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let bytes = result as? Data,
              let value = String(data: bytes, encoding: .utf8) else {
            throw status == errSecItemNotFound ? TransitAPIFailure.rejected : .serviceUnavailable
        }
        return value
    }

    func remove(id: String, origin: String) {
        SecItemDelete(item(id, origin) as CFDictionary)
    }
}


struct TransitRetryHint: Error {
    let failure: TransitAPIFailure
    let seconds: Double
}
