import Foundation
import LocalAuthentication
import Security

public enum APIProviderError: Error, LocalizedError, Equatable {
    case invalidKey
    case unauthorized
    case quotaUnavailable
    case invalidResponse
    case unavailable
    case keychain(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "Enter a valid portal API key starting with sk-."
        case .unauthorized: return "The gateway rejected this API key."
        case .quotaUnavailable: return "The gateway did not return a shared-pool quota."
        case .invalidResponse: return "The gateway returned an invalid usage response."
        case .unavailable: return "The gateway could not be reached."
        case .keychain: return "The API key could not be accessed in macOS Keychain."
        }
    }
}

public enum ProviderKeychain {
    public static func save(_ key: String, profileID: UUID, service: Service) throws {
        let key = try validated(key, service: service)
        let query = attributes(for: profileID, service: service)
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(value) { _, replacement in replacement }
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
            }
        }
        guard status == errSecSuccess else { throw APIProviderError.keychain(status) }
    }

    public static func load(profileID: UUID, service: Service) throws -> String? {
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        var query = attributes(for: profileID, service: service)
        query[kSecUseAuthenticationContext as String] = authentication
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else { throw APIProviderError.keychain(status) }
        return try validated(key, service: service)
    }

    public static func remove(profileID: UUID, service: Service) throws {
        let status = SecItemDelete(attributes(for: profileID, service: service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIProviderError.keychain(status) }
    }

    private static func validated(_ key: String, service: Service) throws -> String {
        try LiteLLMProvider.validatedKey(key, prefix: service == .openRouter ? "sk-or-" : "sk-")
    }
    private static func attributes(for profileID: UUID, service: Service) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.meerkatmeter.app." + service.rawValue.lowercased(),
            kSecAttrAccount as String: profileID.uuidString
        ]
    }
}

public enum LiteLLMProvider {
    public static func endpoint(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard parts.path.hasSuffix("/v1"), !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return parts.url
    }

    public static func fetch(apiKey: String, baseURL: URL) async throws -> UsageSnapshot {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await fetch(apiKey: apiKey, baseURL: baseURL, session: session)
    }

    static func validatedKey(_ value: String, prefix: String = "sk-") throws -> String {
        let key = value.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        guard key.utf8.count > prefix.utf8.count, key.utf8.count <= 1024, key.hasPrefix(prefix), key.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45 || byte == 95
        }) else { throw APIProviderError.invalidKey }
        return key
    }

    static func fetch(apiKey: String, baseURL: URL, session: URLSession, now: Date? = nil) async throws -> UsageSnapshot {
        let key = try validatedKey(apiKey)
        let keyInfo: KeyResponse = try await request("key/info", key: key, baseURL: baseURL, session: session)
        let userID = keyInfo.info.userID?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let teamID = keyInfo.info.teamID?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty

        let budgets: [Budget]
        if let userID {
            let user: UserResponse = try await request("user/info", query: .init(name: "user_id", value: userID), key: key, baseURL: baseURL, session: session)
            guard [user.userID, user.userInfo.userID].compactMap({ $0 }).allSatisfy({ $0 == userID }) else {
                throw APIProviderError.invalidResponse
            }
            if let teamID {
                let teams = (user.teams ?? []).filter { $0.teamID == teamID }
                budgets = teams.contains(where: { $0.window != nil })
                    ? teams
                    : try await teamBudgets(teamID: teamID, key: key, baseURL: baseURL, session: session)
            } else {
                // Without a bound team, use the gateway’s account-level budget.
                budgets = [user.userInfo]
            }
        } else if let teamID {
            budgets = try await teamBudgets(teamID: teamID, key: key, baseURL: baseURL, session: session)
        } else {
            throw APIProviderError.invalidResponse
        }

        let groups = Dictionary(grouping: budgets.compactMap(\.window), by: \.id)
        let windows = groups.values.compactMap { $0.max { $0.usedPercent < $1.usedPercent } }
            .sorted { ($0.durationMinutes ?? Int.max, $0.id) < ($1.durationMinutes ?? Int.max, $1.id) }
        guard !windows.isEmpty else { throw APIProviderError.quotaUnavailable }
        return UsageSnapshot(windows: windows, fetchedAt: now ?? Date(), source: .liteLLM)
    }

    private static func teamBudgets(teamID: String, key: String, baseURL: URL, session: URLSession) async throws -> [Budget] {
        let team: TeamResponse = try await request("team/info", query: .init(name: "team_id", value: teamID), key: key, baseURL: baseURL, session: session)
        guard [team.teamID, team.teamInfo.teamID].compactMap({ $0 }).allSatisfy({ $0 == teamID }) else {
            throw APIProviderError.invalidResponse
        }
        return [team.teamInfo]
    }

    private static func request<Response: Decodable>(
        _ path: String,
        query: URLQueryItem? = nil,
        key: String,
        baseURL: URL,
        session: URLSession
    ) async throws -> Response {
        let endpoint = baseURL.deletingLastPathComponent().appendingPathComponent(path)
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if let query {
            components.queryItems = [query]
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIProviderError.unavailable
        }
        guard let http = response as? HTTPURLResponse else { throw APIProviderError.invalidResponse }
        switch http.statusCode {
        case 401, 403: throw APIProviderError.unauthorized
        case 200..<300: break
        default: throw APIProviderError.unavailable
        }
        guard data.count <= 1_048_576, let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw APIProviderError.invalidResponse
        }
        return decoded
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private struct KeyResponse: Decodable {
        let info: Identity
    }

    private struct Identity: Decodable {
        let userID: String?
        let teamID: String?
        enum CodingKeys: String, CodingKey {
            case userID = "user_id", teamID = "team_id"
        }
    }

    private struct UserResponse: Decodable {
        let userID: String?
        let userInfo: Budget
        let teams: [Budget]?
        enum CodingKeys: String, CodingKey {
            case userID = "user_id", userInfo = "user_info", teams
        }
    }

    private struct TeamResponse: Decodable {
        let teamID: String?
        let teamInfo: Budget
        enum CodingKeys: String, CodingKey {
            case teamID = "team_id", teamInfo = "team_info"
        }
    }

    private struct Budget: Decodable {
        let userID: String?
        let teamID: String?
        let spend: Double?
        let maxBudget: Double?
        let budgetDuration: String?
        let resetAt: String?
        enum CodingKeys: String, CodingKey {
            case userID = "user_id", teamID = "team_id", spend, maxBudget = "max_budget"
            case budgetDuration = "budget_duration", resetAt = "budget_reset_at"
        }

        var window: UsageWindow? {
            guard let spend, let maxBudget, spend.isFinite, maxBudget.isFinite, spend >= 0, maxBudget > 0 else { return nil }
            let used = (spend / maxBudget) * 100
            guard used.isFinite else { return nil }
            let duration: (id: String, name: String, minutes: Int?)
            switch budgetDuration?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "5h", "300m": duration = ("shared_pool.5h", "5h", 300)
            case "7d", "1w", "168h", "10080m": duration = ("shared_pool.7d", "7d", 10080)
            case "1mo", "monthly", "28d", "29d", "30d", "31d": duration = ("shared_pool.monthly", "Monthly", 43200)
            default: duration = ("shared_pool", "Shared pool", nil)
            }
            let reset = resetAt.flatMap { value in
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = iso.date(from: value) { return date }
                iso.formatOptions = .withInternetDateTime
                return iso.date(from: value)
            }
            return UsageWindow(id: duration.id, name: duration.name, usedPercent: used,
                               resetsAt: reset, durationMinutes: duration.minutes)
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
