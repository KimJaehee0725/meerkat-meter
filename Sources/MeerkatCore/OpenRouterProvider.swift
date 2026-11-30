import Foundation

public enum OpenRouterProvider {
    public static let keysURL = URL(string: "https://openrouter.ai/settings/keys")!
    public static let creditsURL = URL(string: "https://openrouter.ai/settings/credits")!
    private static let apiURL = URL(string: "https://openrouter.ai/api/v1")!

    public static func fetch(apiKey: String) async throws -> UsageSnapshot {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await fetch(apiKey: apiKey, session: session)
    }

    static func fetch(apiKey: String, session: URLSession, now: Date? = nil) async throws -> UsageSnapshot {
        let key = try LiteLLMProvider.validatedKey(apiKey, prefix: "sk-or-")
        do {
            let current: Envelope<KeyUsage> = try await request("key", key: key, session: session)
            if current.data.isManagementKey != true {
                return try current.data.snapshot(now: now ?? Date())
            }
        } catch APIProviderError.unauthorized {
            // Management keys can be restricted to the credits endpoint.
        }
        let account: Envelope<AccountCredits> = try await request("credits", key: key, session: session)
        guard account.data.totalCredits.isFinite, account.data.totalUsage.isFinite,
              account.data.totalCredits >= 0, account.data.totalUsage >= 0 else { throw APIProviderError.invalidResponse }
        let balance = account.data.totalCredits - account.data.totalUsage
        return UsageSnapshot(windows: [], fetchedAt: now ?? Date(), source: .openRouter,
                             creditUsage: CreditUsage(scope: .account, used: account.data.totalUsage,
                                                      remaining: balance, total: account.data.totalCredits))
    }

    private static func request<Response: Decodable>(_ path: String, key: String, session: URLSession) async throws -> Response {
        var request = URLRequest(url: apiURL.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIProviderError.invalidResponse }
        switch http.statusCode {
        case 401, 403: throw APIProviderError.unauthorized
        case 200..<300: break
        default: throw APIProviderError.unavailable
        }
        guard data.count <= 256_000, let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw APIProviderError.invalidResponse
        }
        return decoded
    }

    private struct Envelope<Value: Decodable>: Decodable { let data: Value }

    private struct KeyUsage: Decodable {
        let limit: Double?
        let limitRemaining: Double?
        let limitReset: String?
        let usage: Double?
        let isManagementKey: Bool?

        enum CodingKeys: String, CodingKey {
            case limit, usage, limitRemaining = "limit_remaining", limitReset = "limit_reset", isManagementKey = "is_management_key"
        }

        func snapshot(now: Date) throws -> UsageSnapshot {
            if let limit, let remaining = limitRemaining {
                guard limit.isFinite, limit >= 0, remaining.isFinite else { throw APIProviderError.invalidResponse }
                let used = max(0, limit - remaining)
                guard used.isFinite else { throw APIProviderError.invalidResponse }
                let percent = limit == 0 || remaining <= 0 ? 100 : (used / limit) * 100
                let (name, minutes, component): (String, Int?, Calendar.Component?)
                switch limitReset {
                case "daily": (name, minutes, component) = ("Daily", 1_440, .day)
                case "weekly": (name, minutes, component) = ("Weekly", 10_080, .weekOfYear)
                case "monthly": (name, minutes, component) = ("Monthly", 43_200, .month)
                default: (name, minutes, component) = ("Key limit", nil, nil)
                }
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                calendar.firstWeekday = 2
                let reset = component.flatMap { calendar.dateInterval(of: $0, for: now)?.end }
                let window = UsageWindow(id: "openrouter.key_limit", name: name, usedPercent: percent,
                                         resetsAt: reset, durationMinutes: minutes)
                return UsageSnapshot(windows: [window], fetchedAt: now, source: .openRouter,
                                     creditUsage: CreditUsage(scope: .key, used: used, remaining: remaining, total: limit))
            }
            guard let usage, usage.isFinite, usage >= 0 else { throw APIProviderError.invalidResponse }
            return UsageSnapshot(windows: [], fetchedAt: now, source: .openRouter,
                                 creditUsage: CreditUsage(scope: .key, used: usage, remaining: nil, total: nil))
        }
    }

    private struct AccountCredits: Decodable {
        let totalCredits: Double
        let totalUsage: Double
        enum CodingKeys: String, CodingKey { case totalCredits = "total_credits", totalUsage = "total_usage" }
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
