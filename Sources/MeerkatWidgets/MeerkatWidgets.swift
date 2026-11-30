import SwiftUI
import WidgetKit
import AppIntents
import Darwin

private func loadWidgetState() throws -> StoredState {
    guard let user = getpwuid(getuid()), let directory = user.pointee.pw_dir else { throw CocoaError(.fileReadUnknown) }
    let path = URL(fileURLWithPath: String(cString: directory)).appendingPathComponent("Library/Application Support/MeerkatMeter/state.json")
    return try JSONDecoder().decode(StoredState.self, from: Data(contentsOf: path))
}

struct ProfileEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "프로필"
    static var defaultQuery = ProfileQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}
struct ProfileQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProfileEntity] { all().filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [ProfileEntity] { all() }
    private func all() -> [ProfileEntity] { (try? loadWidgetState().profiles.map { ProfileEntity(id: $0.id.uuidString, name: $0.name) }) ?? [] }
}
struct UsageConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "프로필 선택"
    static var description = IntentDescription("표시할 프로필을 선택합니다. 선택하지 않으면 전체 프로필을 표시합니다.")
    @Parameter(title: "프로필") var profiles: [ProfileEntity]?
}
struct RefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "갱신 요청"
    @Parameter(title: "프로필 ID") var ids: String
    init() { ids = "" }
    init(ids: String) { self.ids = ids }
    func perform() async throws -> some IntentResult {
        guard let user = getpwuid(getuid()), let directory = user.pointee.pw_dir else { throw CocoaError(.fileWriteUnknown) }
        let path = URL(fileURLWithPath: String(cString: directory)).appendingPathComponent("Library/Application Support/MeerkatMeter/WidgetRequests/request.json")
        let request: [String: Any] = ["ids": ids, "requestID": UUID().uuidString, "timestamp": Date().timeIntervalSince1970]
        let data = try JSONSerialization.data(withJSONObject: request)
        let file = try FileHandle(forWritingTo: path)
        defer { try? file.close() }
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: data)
        return .result()
    }
}
struct UsageEntry: TimelineEntry { let date: Date; let profiles: [Profile]; let settings: AppSettings; let failed: Bool }
struct UsageProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { UsageEntry(date: .now, profiles: [], settings: AppSettings(), failed: false) }
    func snapshot(for configuration: UsageConfigurationIntent, in context: Context) async -> UsageEntry { entry(configuration, context) }
    func timeline(for configuration: UsageConfigurationIntent, in context: Context) async -> Timeline<UsageEntry> {
        Timeline(entries: [entry(configuration, context)], policy: .after(Date().addingTimeInterval(900)))
    }
    private func entry(_ config: UsageConfigurationIntent, _ context: Context) -> UsageEntry {
        guard let state = try? loadWidgetState() else { return UsageEntry(date: .now, profiles: [], settings: AppSettings(), failed: true) }
        let selected = Set((config.profiles ?? []).map(\.id))
        let filtered = state.profiles.filter { selected.isEmpty || selected.contains($0.id.uuidString) }
        let limit = context.family == .systemSmall ? 1 : context.family == .systemMedium ? 3 : 6
        return UsageEntry(date: .now, profiles: Array(filtered.prefix(limit)), settings: state.settings, failed: false)
    }
}
struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry
    private var refreshURL: URL {
        var components = URLComponents(string: "meerkatmeter://refresh")!
        components.queryItems = [URLQueryItem(name: "ids", value: entry.profiles.map { $0.id.uuidString }.joined(separator: ","))]
        return components.url!
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Meerkat Meter").font(.headline)
                Spacer()
                if !entry.profiles.isEmpty {
                    Button(intent: RefreshIntent(ids: entry.profiles.map { $0.id.uuidString }.joined(separator: ","))) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).accessibilityLabel("표시된 프로필 갱신 요청")
                }
            }
            if entry.profiles.isEmpty {
                Text(entry.failed ? "앱 데이터를 읽을 수 없습니다" : "앱에서 프로필을 추가하세요").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(entry.profiles) { profile in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(profile.name).font(.subheadline.bold()).lineLimit(1); Spacer(); if profile.error != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) } }
                        if let snapshot = profile.snapshot {
                            if let credits = snapshot.creditUsage {
                                HStack {
                                    Text(credits.showsRemaining(profile.showRemaining) ? (credits.scope == .account ? "계정 크레딧" : "키 한도 잔액") : "사용액")
                                    Spacer()
                                    Text(UsageFormatting.credits(credits.displayAmount(showRemaining: profile.showRemaining))).bold()
                                }.font(.caption)
                            }
                            ForEach(Array(snapshot.windows.prefix(family == .systemSmall ? 2 : 3))) { window in
                                HStack {
                                    Text(window.name).lineLimit(1)
                                    Spacer()
                                    Text(UsageFormatting.percent(profile.showRemaining ? window.remaining : window.usedPercent)).bold()
                                    if family == .systemLarge, let reset = window.resetsAt { Text(reset, style: .relative).foregroundStyle(.secondary) }
                                }.font(.caption)
                            }
                            if UsageFormatting.isStale(snapshot, settings: entry.settings) { Text("오래된 데이터").font(.caption2).foregroundStyle(.orange) }
                        } else { Text(profile.error ?? "데이터 없음").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
            }
            Spacer(minLength: 0)
        }.containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(entry.profiles.isEmpty ? nil : refreshURL)
    }
}
@main struct MeerkatWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "MeerkatUsage", intent: UsageConfigurationIntent.self, provider: UsageProvider()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName("Meerkat Meter")
            .description("프로필별 사용량을 확인합니다.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
