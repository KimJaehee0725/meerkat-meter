import AppKit
import Combine
import Foundation
import MeerkatCore
import ServiceManagement
import UserNotifications
import WidgetKit

struct PendingSession: Identifiable { var id: String; var receivedAt: Date }

@MainActor final class AppModel: ObservableObject {
    @Published var state: StoredState
    @Published var refreshing: Set<UUID> = []
    @Published var launchingClaude: Set<UUID> = []
    @Published var pendingSessions: [PendingSession] = []
    @Published var notice: String?
    @Published private var apiKeyConfigured: Set<UUID> = []
    var onChange: (() -> Void)?
    private var timer: Timer?
    private var inboxTimer: Timer?
    private var providers: [UUID: CodexProvider] = [:]
    private var lastAttempt: [UUID: Date] = [:]
    private var assignedSessions: [String: UUID] = [:]
    private var warned: [String: Set<Int>] = [:]
    private var failed: Set<UUID> = []
    private var initial = true
    private var persistenceBlocked = false
    private var cleanupTasks: [Task<Void, Never>] = []
    private var lastWidgetRequest: String?
    var manualClaudeProfiles: [Profile] {
        state.profiles.filter { $0.service == .claude && !ClaudeBridge.isManaged($0.id) }
    }
    init() {
        do { state = try SharedStorage.load() }
        catch {
            state = StoredState()
            if FileManager.default.fileExists(atPath: SharedStorage.stateURL.path) {
                let backup = SharedStorage.directory.appendingPathComponent("unreadable-state-\(UUID().uuidString).json")
                do {
                    try FileManager.default.copyItem(at: SharedStorage.stateURL, to: backup)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
                    notice = "읽지 못한 설정을 별도 파일로 보존했습니다. / Saved a copy of the unreadable settings."
                } catch { persistenceBlocked = true; notice = "기존 설정을 보존하기 위해 저장을 중지했습니다. / Saving is disabled to preserve existing settings." }
            }
        }
        if let data = UserDefaults.standard.data(forKey: "sessionAssignments"), let value = try? JSONDecoder().decode([String: UUID].self, from: data) { assignedSessions = value }
        if let data = UserDefaults.standard.data(forKey: "alertState"), let value = try? JSONDecoder().decode([String: Set<Int>].self, from: data) { warned = value }
        failed = Set((UserDefaults.standard.stringArray(forKey: "failedProfiles") ?? []).compactMap(UUID.init(uuidString:)))
        for profile in state.profiles where profile.service.usesAPIKey {
            if (try? ProviderKeychain.load(profileID: profile.id, service: profile.service)) != nil { apiKeyConfigured.insert(profile.id) }
        }
        schedule()
        prepareWidgetRequests()
        inboxTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.consumeInbox(); self?.consumeWidgetRequest() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in await self?.refresh(id: nil) } }
    }
    func t(_ ko: String, _ en: String) -> String { state.settings.language == "ko" ? ko : en }
    func start() {
        Diagnostics.record(.started); save()
        Task {
            await refresh(id: nil)
            let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
            if !state.settings.githubRepository.isEmpty && Date().timeIntervalSince(last) > 86400 { await checkForUpdates(automatically: true) }
        }
    }
    func save() {
        state.settings.refreshMinutes = max(10, state.settings.refreshMinutes.isFinite ? state.settings.refreshMinutes : 30)
        state.settings.thresholds = state.settings.thresholds.filter(\.isFinite).map { max(0, min(100, $0)) }
        if state.settings.thresholds.isEmpty { state.settings.thresholds = [20, 10] }
        for index in state.profiles.indices {
            if let values = state.profiles[index].customThresholds { state.profiles[index].customThresholds = values.filter(\.isFinite).map { max(0, min(100, $0)) } }
        }
        do { if !persistenceBlocked { try SharedStorage.save(state) } }
        catch { Diagnostics.record(.persistenceFailed); notice = t("설정을 저장하지 못했습니다.", "Could not save settings.") }
        NSApp.setActivationPolicy(state.settings.showDockIcon ? .regular : .accessory)
        if !initial { schedule() }; initial = false
        onChange?()
        WidgetCenter.shared.reloadAllTimelines()
        let wanted = state.settings.launchAtLogin
        if Bundle.main.bundleURL.pathExtension == "app" && ProcessInfo.processInfo.environment["MEERKAT_TESTING"] != "1" {
            do {
                if wanted && SMAppService.mainApp.status == .notRegistered { try SMAppService.mainApp.register() }
                else if !wanted && SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            } catch { notice = t("자동 시작 설정을 적용하지 못했습니다. 시스템 설정에서 확인하세요.", "Check Login Items in System Settings to enable automatic launch.") }
        }
    }
    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(10, state.settings.refreshMinutes) * 60, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh(id: nil) } }
    }
    func addProfile(service: Service) {
        let count = state.profiles.filter { $0.service == service }.count
        state.profiles.append(Profile(name: count == 0 ? service.title : "\(service.title) \(count + 1)", service: service)); save()
    }
    func deleteProfile(id: UUID) {
        guard let profile = state.profiles.first(where: { $0.id == id }) else { return }
        if profile.service.usesAPIKey {
            do { try ProviderKeychain.remove(profileID: id, service: profile.service) }
            catch {
                notice = t("키체인에서 API 키를 삭제하지 못했습니다.", "Could not remove the API key from Keychain.")
                return
            }
            apiKeyConfigured.remove(id)
        }
        if profile.service == .claude {
            do { try ClaudeBridge.disconnectProfile(id) }
            catch {
                notice = t("Claude Code 연동 해제에 실패했습니다. 해당 프로필의 상태 표시줄 설정을 확인하세요.", "Could not disconnect Claude Code. Check this profile’s status line settings.")
                return
            }
        }
        let provider = providers.removeValue(forKey: id)
        state.profiles.removeAll { $0.id == id }
        for sessionID in assignedSessions.filter({ $0.value == id }).keys { try? ClaudeBridge.removeSession(id: sessionID) }
        assignedSessions = assignedSessions.filter { $0.value != id }
        persistAssignments()
        // This directory belongs exclusively to this app. Never remove the user's normal Codex home.
        let directory = SharedStorage.directory.appendingPathComponent("Codex", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
        cleanupTasks.append(Task {
            await provider?.stop()
            do { if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) } }
            catch { notice = t("프로필의 인증 파일을 삭제하지 못했습니다.", "Could not remove the profile's authentication files.") }
        })
        save()
    }
    func moveProfile(id: UUID, offset: Int) {
        guard let i = state.profiles.firstIndex(where: { $0.id == id }), state.profiles.indices.contains(i + offset) else { return }
        state.profiles.swapAt(i, i + offset); save()
    }
    func refresh(id requestedID: UUID?) async {
        let ids = state.profiles.filter { requestedID == nil || $0.id == requestedID }.map(\.id)
        for id in ids {
            guard !refreshing.contains(id), Date().timeIntervalSince(lastAttempt[id] ?? .distantPast) > 3,
                  let profile = state.profiles.first(where: { $0.id == id }) else { continue }
            refreshing.insert(id); lastAttempt[id] = Date()
            switch profile.service {
            case .codex:
                let provider = providerFor(id)
                do { let snapshot = try await provider.fetch(); apply(snapshot, id: id) }
                catch { setFailure(id, message: t("Codex 연결을 확인하고 다시 로그인하세요.", "Check the Codex connection and sign in again.")) }
            case .claude:
                let previous = profile.snapshot?.fetchedAt
                consumeInbox()
                if ClaudeBridge.isManaged(id) {
                    do {
                        let snapshot = try await ClaudeUsageProvider.fetch(profileID: id)
                        apply(snapshot, id: id)
                    } catch {
                        setFailure(id, message: t("Claude 사용량을 조회하지 못했습니다. 이 프로필에서 Claude 로그인 상태를 확인하세요.", "Could not fetch Claude usage. Check the Claude sign-in for this profile."))
                    }
                } else if requestedID != nil {
                    let current = state.profiles.first(where: { $0.id == id })?.snapshot?.fetchedAt
                    notice = current != previous
                        ? t("Claude Code의 새 사용량을 반영했습니다.", "Updated usage from Claude Code.")
                        : t("Claude Code에서 새 사용량이 전달되지 않았습니다.", "Claude Code did not report new usage.")
                }
            case .liteLLM, .openRouter:
                await refreshKeyService(id: id, service: profile.service)
            }
            refreshing.remove(id)
        }
        save()
    }
    func hasAPIKey(id: UUID) -> Bool {
        apiKeyConfigured.contains(id)
    }
    func saveAPIKey(_ key: String, id: UUID, liteLLMEndpoint: String? = nil) throws {
        guard let index = state.profiles.firstIndex(where: { $0.id == id && $0.service.usesAPIKey }),
              !refreshing.contains(id) else { throw ModelError.invalidInput }
        let profile = state.profiles[index]
        let endpoint: URL?
        if profile.service == .liteLLM {
            guard let value = liteLLMEndpoint.flatMap(LiteLLMProvider.endpoint) else { throw ModelError.invalidInput }
            if hasAPIKey(id: id), let saved = profile.liteLLMBaseURL, value.absoluteString != saved { throw ModelError.invalidInput }
            endpoint = value
        } else { endpoint = nil }
        try ProviderKeychain.save(key, profileID: id, service: profile.service)
        state.profiles[index].liteLLMBaseURL = endpoint?.absoluteString
        apiKeyConfigured.insert(id)
        clearKeyServiceStatus(at: index)
        save()
        Task { await refresh(id: id) }
    }
    func removeAPIKey(id: UUID) throws {
        guard let index = state.profiles.firstIndex(where: { $0.id == id && $0.service.usesAPIKey }),
              !refreshing.contains(id) else { throw ModelError.invalidInput }
        try ProviderKeychain.remove(profileID: id, service: state.profiles[index].service)
        apiKeyConfigured.remove(id)
        clearKeyServiceStatus(at: index)
        save()
    }
    private func clearKeyServiceStatus(at index: Int) {
        let id = state.profiles[index].id
        state.profiles[index].snapshot = nil
        state.profiles[index].error = nil
        lastAttempt.removeValue(forKey: id)
        warned.removeValue(forKey: id.uuidString)
        failed.remove(id)
        if let data = try? JSONEncoder().encode(warned) { UserDefaults.standard.set(data, forKey: "alertState") }
        UserDefaults.standard.set(failed.map(\.uuidString), forKey: "failedProfiles")
    }
    private func refreshKeyService(id: UUID, service: Service) async {
        do {
            guard let key = try ProviderKeychain.load(profileID: id, service: service) else {
                apiKeyConfigured.remove(id)
                return
            }
            apiKeyConfigured.insert(id)
            let snapshot: UsageSnapshot
            if service == .openRouter {
                snapshot = try await OpenRouterProvider.fetch(apiKey: key)
            } else {
                guard let endpoint = state.profiles.first(where: { $0.id == id })?.liteLLMBaseURL.flatMap(LiteLLMProvider.endpoint) else {
                    return
                }
                snapshot = try await LiteLLMProvider.fetch(apiKey: key, baseURL: endpoint)
            }
            apply(snapshot, id: id)
        } catch APIProviderError.unauthorized {
            setFailure(id, message: t("이 프로필의 API 키 또는 키 권한을 확인하세요.", "Check this profile’s API key and key permissions."))
        } catch APIProviderError.quotaUnavailable {
            setFailure(id, message: t("포털 응답에 공유 풀 사용량이 없습니다.", "The portal response did not include shared pool usage."))
        } catch APIProviderError.keychain(_) {
            setFailure(id, message: t("키체인에서 API 키를 읽지 못했습니다.", "Could not read the API key from Keychain."))
        } catch {
            setFailure(id, message: t("\(service.title) 사용량을 조회하지 못했습니다.", "Could not fetch \(service.title) usage."))
        }
    }
    private func providerFor(_ id: UUID) -> CodexProvider { if let p = providers[id] { return p }; let p = CodexProvider(profileID: id); providers[id] = p; return p }
    func stopAll() async {
        timer?.invalidate(); inboxTimer?.invalidate()
        for provider in providers.values { await provider.stop() }
        for task in cleanupTasks { await task.value }
        providers.removeAll()
    }
    func loginCodex(id: UUID) async {
        guard !refreshing.contains(id) else { return }
        refreshing.insert(id)
        do {
            if let url = try await providerFor(id).login(), state.profiles.contains(where: { $0.id == id }) {
                if NSWorkspace.shared.open(url) {
                    notice = t("브라우저에서 로그인을 완료한 뒤 지금 갱신을 누르세요.", "Finish signing in in your browser, then choose Refresh now.")
                } else {
                    setFailure(id, message: t("로그인 주소를 열지 못했습니다. 기본 브라우저를 확인하세요.", "Could not open the sign-in page. Check your default browser."))
                }
            }
        } catch { setFailure(id, message: t("Codex를 실행하지 못했습니다. 공식 설치 여부를 확인하세요.", "Could not start Codex. Check the official installation.")) }
        refreshing.remove(id); save()
    }
    func openClaude(id: UUID, login: Bool = false) async {
        guard state.profiles.contains(where: { $0.id == id && $0.service == .claude }),
              launchingClaude.insert(id).inserted else { return }
        defer { launchingClaude.remove(id) }
        do {
            let workspace = NSWorkspace.shared
            guard let terminal = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let launcher = try ClaudeBridge.prepareLauncher(profileID: id, login: login)
            let configuration = NSWorkspace.OpenConfiguration()
            _ = try await workspace.open([launcher], withApplicationAt: terminal, configuration: configuration)
            if login {
                notice = t("브라우저에서 이 프로필의 Claude 계정으로 로그인한 뒤 지금 갱신을 누르세요.", "Sign in with this profile’s Claude account in your browser, then choose Refresh now.")
            }
        } catch {
            notice = t("Claude Code를 열지 못했습니다. 터미널과 이 프로필의 연동 설정을 확인하세요.", "Could not open Claude Code. Check Terminal and this profile’s integration settings.")
        }
    }
    func saveManual(id: UUID, fiveHour: Double?, weekly: Double?) throws {
        guard let profile = state.profiles.first(where: { $0.id == id }), profile.service == .claude else { throw ModelError.invalidInput }
        let values = [fiveHour, weekly].compactMap { $0 }
        guard !values.isEmpty, values.allSatisfy({ $0.isFinite && (0...100).contains($0) }) else { throw ModelError.invalidInput }
        var windows: [UsageWindow] = []
        if let value = fiveHour { windows.append(.init(id: "five_hour", name: "5h", usedPercent: value)) }
        if let value = weekly { windows.append(.init(id: "seven_day", name: "Weekly", usedPercent: value)) }
        apply(.init(windows: windows, source: .manual), id: id); save()
    }
    func installClaudeBridge() throws { try ClaudeBridge.install(); notice = t("Claude Code 연동을 설정했습니다. 새 세션을 시작하고 연결할 프로필을 선택하세요.", "Claude Code bridge installed. Start a session and assign its profile.") }
    func uninstallClaudeBridge() throws { try ClaudeBridge.uninstall(); notice = t("기존 Claude Code 상태 표시줄 설정을 복원했습니다.", "Restored the previous Claude Code status line.") }
    func assignSession(sessionID: String, profileID: UUID) {
        guard manualClaudeProfiles.contains(where: { $0.id == profileID }) else { return }
        assignedSessions[sessionID] = profileID; persistAssignments(); consumeInbox()
    }
    private func persistAssignments() { if let data = try? JSONEncoder().encode(assignedSessions) { UserDefaults.standard.set(data, forKey: "sessionAssignments") } }
    private func prepareWidgetRequests() {
        let url = SharedStorage.directory.appendingPathComponent("WidgetRequests/request.json")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        } catch { Diagnostics.record(.persistenceFailed) }
    }
    private func consumeWidgetRequest() {
        let url = SharedStorage.directory.appendingPathComponent("WidgetRequests/request.json")
        guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count < 16_384,
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let requestID = request["requestID"] as? String, requestID != lastWidgetRequest,
              let timestamp = request["timestamp"] as? Double, abs(Date().timeIntervalSince1970 - timestamp) < 120 else { return }
        lastWidgetRequest = requestID
        let raw = request["ids"] as? String ?? ""
        let ids = raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        Task { if ids.isEmpty { await refresh(id: nil) } else { for id in ids { await refresh(id: id) } } }
    }
    private func consumeInbox() {
        do {
            let events = try ClaudeBridge.readPending()
            let oldPending = pendingSessions.map(\.id)
            let manualIDs = Set(manualClaudeProfiles.map(\.id))
            pendingSessions = manualIDs.isEmpty ? [] : events.filter { event in
                assignedSessions[event.id].map { !manualIDs.contains($0) } ?? true
            }.map { PendingSession(id: $0.id, receivedAt: $0.receivedAt) }
            var changed = false
            for event in events {
                guard let id = assignedSessions[event.id], manualIDs.contains(id) else { continue }
                if applyClaudeObservation(event.snapshot, profileID: id) { changed = true }
                try ClaudeBridge.removeEvent(id: event.id)
            }
            for profile in state.profiles where profile.service == .claude && !manualIDs.contains(profile.id) {
                let inbox = ClaudeBridge.profileBridgeDirectory(profile.id).appendingPathComponent("ClaudeInbox")
                let observations = try ClaudeBridge.readPending(directory: inbox, newestFirst: true)
                if let newest = observations.max(by: { $0.receivedAt < $1.receivedAt }),
                   applyClaudeObservation(newest.snapshot, profileID: profile.id) { changed = true }
            }
            if changed { save() } else if oldPending != pendingSessions.map(\.id) { onChange?() }
        } catch { notice = t("Claude 연동 데이터를 읽지 못했습니다.", "Could not read Claude bridge data.") }
    }
    private func applyClaudeObservation(_ snapshot: UsageSnapshot, profileID: UUID) -> Bool {
        guard let profile = state.profiles.first(where: { $0.id == profileID && $0.service == .claude }),
              snapshot.fetchedAt > (profile.snapshot?.fetchedAt ?? .distantPast) else { return false }
        apply(snapshot, id: profileID)
        return true
    }
    private func apply(_ snapshot: UsageSnapshot, id: UUID) {
        guard let i = state.profiles.firstIndex(where: { $0.id == id }) else { return }
        state.profiles[i].snapshot = snapshot; state.profiles[i].error = nil; failed.remove(id)
        Diagnostics.record(.refreshSucceeded)
        UserDefaults.standard.set(failed.map(\.uuidString), forKey: "failedProfiles")
        guard let remaining = UsageFormatting.lowestRemaining(snapshot) else { return }
        let thresholds = state.profiles[i].customThresholds ?? state.settings.thresholds
        let key = id.uuidString
        var sent = warned[key] ?? []
        for threshold in thresholds where remaining > threshold { sent.remove(Int(threshold)) }
        let reached = thresholds.filter { remaining <= $0 && !sent.contains(Int($0)) }
        if !reached.isEmpty {
            notify(title: state.profiles[i].name, body: t("사용량이 한도에 가까워졌습니다.", "Usage is approaching its limit."))
            reached.forEach { sent.insert(Int($0)) }
        }
        warned[key] = sent
        if let data = try? JSONEncoder().encode(warned) { UserDefaults.standard.set(data, forKey: "alertState") }
    }
    private func setFailure(_ id: UUID, message: String) {
        guard let i = state.profiles.firstIndex(where: { $0.id == id }) else { return }
        state.profiles[i].error = message
        Diagnostics.record(.refreshFailed)
        if failed.insert(id).inserted { notify(title: state.profiles[i].name, body: t("사용량을 갱신하지 못했습니다.", "Usage refresh failed.")) }
        UserDefaults.standard.set(failed.map(\.uuidString), forKey: "failedProfiles")
    }
    func requestNotifications() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    private func notify(title: String, body: String) {
        guard state.settings.notificationsEnabled else { return }
        let content = UNMutableNotificationContent(); content.title = title; content.body = body
        UNUserNotificationCenter.current().add(.init(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    func checkForUpdates(automatically: Bool = false) async {
        let repo = state.settings.githubRepository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard repo.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) != nil,
              let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { notice = t("GitHub 저장소를 owner/repository 형식으로 입력하세요.", "Enter the GitHub repository as owner/repository."); return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = try JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = release["tag_name"] as? String else { throw ModelError.invalidInput }
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
            UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            if latest.compare(current, options: .numeric) == .orderedDescending {
                notice = t("새 버전 \(tag)이 있습니다. GitHub에서 설치 파일을 받으세요.", "Version \(tag) is available on GitHub.")
                if UserDefaults.standard.string(forKey: "notifiedVersion") != tag { notify(title: "Meerkat Meter", body: t("새 버전이 있습니다.", "An update is available.")); UserDefaults.standard.set(tag, forKey: "notifiedVersion") }
                if !automatically { NSWorkspace.shared.open(URL(string: "https://github.com/\(repo)/releases/latest")!) }
            } else if !automatically { notice = t("최신 버전입니다.", "You are up to date.") }
        } catch { if !automatically { notice = t("업데이트를 확인하지 못했습니다.", "Could not check for updates.") } }
    }
    enum ModelError: LocalizedError { case invalidInput
        var errorDescription: String? { "0에서 100 사이의 비율을 입력하세요. / Enter a percentage from 0 to 100." }
    }
}
