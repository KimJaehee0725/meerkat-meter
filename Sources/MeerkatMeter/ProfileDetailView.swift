import SwiftUI
import MeerkatCore

struct ProfileDetailView: View {
    @ObservedObject var model: AppModel
    let profileID: UUID
    @State private var fiveHour = ""
    @State private var weekly = ""
    @State private var inputError: String?
    @State private var apiKey = ""
    @State private var liteLLMURLDraft: String?
    @State private var apiKeyError: String?

    private var profile: Profile? { model.state.profiles.first { $0.id == profileID } }
    private func binding<T>(_ keyPath: WritableKeyPath<Profile, T>, fallback: T) -> Binding<T> {
        Binding(get: { profile?[keyPath: keyPath] ?? fallback }, set: { value in
            guard let index = model.state.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            model.state.profiles[index][keyPath: keyPath] = value; model.save()
        })
    }
    private var customEnabled: Binding<Bool> {
        Binding(get: { profile?.customThresholds != nil }, set: { enabled in
            guard let index = model.state.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            model.state.profiles[index].customThresholds = enabled ? model.state.settings.thresholds : nil; model.save()
        })
    }
    private func threshold(_ index: Int) -> Binding<Double> {
        Binding(get: { let values = profile?.customThresholds ?? []; return values.indices.contains(index) ? values[index] : (index == 0 ? 20 : 10) }, set: { value in
            guard let i = model.state.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            var values = model.state.profiles[i].customThresholds ?? [20, 10]
            while values.count <= index { values.append(10) }
            values[index] = min(100, max(0, value)); model.state.profiles[i].customThresholds = values; model.save()
        })
    }
    var body: some View {
        Form {
            if let profile {
                Section(model.t("프로필", "Profile")) {
                    TextField(model.t("이름", "Name"), text: binding(\.name, fallback: ""))
                    LabeledContent(model.t("서비스", "Service"), value: profile.service.title)
                    Toggle(model.t("상태바에 표시", "Show in menu bar"), isOn: binding(\.showInMenuBar, fallback: true))
                    Picker(model.t("표시 값", "Show"), selection: binding(\.showRemaining, fallback: true)) { Text(model.t("잔여량", "Remaining")).tag(true); Text(model.t("사용량", "Used")).tag(false) }
                }
                Section(model.t("현재 상태", "Current status")) {
                    if let snapshot = profile.snapshot {
                        if let credits = snapshot.creditUsage {
                            CreditUsageRows(credits: credits, model: model)
                        }
                        ForEach(snapshot.windows) { window in
                            LabeledContent(window.name, value: UsageFormatting.percent(profile.showRemaining ? window.remaining : window.usedPercent))
                            if let reset = window.resetsAt { LabeledContent(model.t("초기화", "Resets")) { Text(reset, format: .dateTime.month().day().hour().minute()) } }
                        }
                        LabeledContent(model.t("마지막 갱신", "Last updated")) { Text(snapshot.fetchedAt, format: .dateTime.month().day().hour().minute()) }
                        LabeledContent(model.t("출처", "Source"), value: sourceName(snapshot.source))
                        if UsageFormatting.isStale(snapshot, settings: model.state.settings) { Text(model.t("오래된 값입니다.", "This value is stale.")).foregroundStyle(.orange) }
                    } else if profile.service == .claude {
                        Text(model.t("Claude Code에서 받은 사용량이 없습니다.", "No usage received from Claude Code yet."))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(model.t("아직 사용량이 없습니다.", "No usage data yet.")).foregroundStyle(.secondary)
                    }
                    if let error = profile.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    Button(model.t("지금 갱신", "Refresh now")) { Task { await model.refresh(id: profileID) } }.disabled(model.refreshing.contains(profileID))
                }
                Section(model.t("연결", "Connection")) {
                    switch profile.service {
                    case .codex:
                        Button(model.t("Codex 로그인", "Sign in to Codex")) { Task { await model.loginCodex(id: profileID) } }
                            .disabled(model.refreshing.contains(profileID))
                        Text(model.t("별도 로그인으로 사용량을 조회합니다.", "Sign in separately to retrieve usage.")).font(.caption).foregroundStyle(.secondary)
                    case .claude:
                        Button(model.t("Claude 로그인", "Sign in to Claude")) { Task { await model.openClaude(id: profileID, login: true) } }
                            .disabled(model.launchingClaude.contains(profileID))
                        Button(model.t("Claude Code 열기", "Open Claude Code")) { Task { await model.openClaude(id: profileID) } }
                            .disabled(model.launchingClaude.contains(profileID))
                        Text(model.t("Claude 로그인 후 이 프로필의 사용량을 자동으로 갱신합니다.", "After signing in to Claude, this profile refreshes usage automatically."))
                            .font(.caption).foregroundStyle(.secondary)
                    case .liteLLM, .openRouter:
                        apiKeyConnection(service: profile.service)
                    }
                }
                if profile.service == .claude {
                    Section(model.t("수동 입력", "Manual entry")) {
                        Text(model.t("저장하면 기존 수동 값이 교체됩니다. 입력하지 않은 항목은 표시되지 않습니다.", "Saving replaces the current values. Blank fields will not be shown.")).font(.caption).foregroundStyle(.secondary)
                        TextField(model.t("5시간 사용량 (%)", "5-hour used (%)"), text: $fiveHour)
                        TextField(model.t("주간 사용량 (%)", "Weekly used (%)"), text: $weekly)
                        Button(model.t("수동 값 저장", "Save manual values")) { saveManual() }
                        if let inputError { Text(inputError).foregroundStyle(.red) }
                    }
                }
                Section(model.t("알림 기준", "Alert thresholds")) {
                    Toggle(model.t("이 프로필에 별도 기준 사용", "Use custom thresholds"), isOn: customEnabled)
                    if profile.customThresholds != nil {
                        HStack { Text(model.t("잔여량", "Remaining")); Spacer(); TextField("", value: threshold(0), format: .number).frame(width: 52); Text("%"); TextField("", value: threshold(1), format: .number).frame(width: 52); Text("%") }
                    }
                }
            }
        }.formStyle(.grouped)
    }
    private func apiKeyConnection(service: Service) -> some View {
        Group {
            if service == .liteLLM {
                TextField("Base URL", text: Binding(
                    get: { liteLLMURLDraft ?? profile?.liteLLMBaseURL ?? "" },
                    set: { liteLLMURLDraft = $0 }
                ), prompt: Text("https://gateway.example/v1"))
                    .disabled(model.hasAPIKey(id: profileID) && profile?.liteLLMBaseURL != nil)
            } else {
                Text(model.t("일반 키는 키 사용량과 한도를, 관리 키는 계정 크레딧을 조회합니다.", "A standard key shows key usage and limits. A management key shows account credits."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            SecureField(service == .liteLLM ? model.t("포털 발급 API 키", "Portal-issued API key") : "OpenRouter API Key", text: $apiKey)
            LabeledContent(model.t("키 상태", "Key status"), value: model.hasAPIKey(id: profileID)
                ? model.t("키체인에 저장됨", "Saved in Keychain")
                : model.t("저장된 키 없음", "No saved key"))
            if let apiKeyError {
                Text(apiKeyError).foregroundStyle(.red)
            }
            HStack {
                Button(model.hasAPIKey(id: profileID)
                    ? model.t("키 교체 및 갱신", "Replace key and refresh")
                    : model.t("키 저장 및 갱신", "Save key and refresh")) {
                    saveAPIKey()
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.refreshing.contains(profileID))
                if model.hasAPIKey(id: profileID) {
                    Button(model.t("저장된 키 삭제", "Remove saved key"), role: .destructive) {
                        updateAPIKey { try model.removeAPIKey(id: profileID) }
                    }
                    .disabled(model.refreshing.contains(profileID))
                }
            }
            if service == .liteLLM {
                if let endpoint = profile?.liteLLMBaseURL.flatMap(LiteLLMProvider.endpoint) {
                    Link(model.t("포털에서 사용량 상세 보기", "View usage details in portal"), destination: endpoint.appendingPathComponent("usage"))
                }
            } else {
                Link(model.t("OpenRouter 키 설정 열기", "Open OpenRouter key settings"), destination: OpenRouterProvider.keysURL)
                Link(model.t("OpenRouter 크레딧 보기", "View OpenRouter credits"), destination: OpenRouterProvider.creditsURL)
            }
        }
    }
    private func saveAPIKey() {
        let endpoint = liteLLMURLDraft ?? profile?.liteLLMBaseURL
        if profile?.service == .liteLLM && endpoint.flatMap(LiteLLMProvider.endpoint) == nil {
            apiKeyError = model.t("/v1으로 끝나는 HTTPS Base URL을 입력하세요.", "Enter an HTTPS Base URL ending in /v1.")
            return
        }
        let key = apiKey
        apiKey.removeAll()
        updateAPIKey { try model.saveAPIKey(key, id: profileID, liteLLMEndpoint: endpoint) }
    }
    private func updateAPIKey(_ update: () throws -> Void) {
        do {
            try update()
            apiKeyError = nil
        } catch APIProviderError.invalidKey {
            apiKeyError = model.t("이 서비스에서 발급한 API 키 형식을 확인하세요.", "Check the API key format for this service.")
        } catch APIProviderError.keychain(_) {
            apiKeyError = model.t("macOS 키체인에서 API 키를 업데이트하지 못했습니다.", "Could not update the API key in macOS Keychain.")
        } catch {
            apiKeyError = model.t("API 키를 업데이트하지 못했습니다.", "Could not update the API key.")
        }
    }
    private func sourceName(_ source: ValueSource) -> String {
        switch source {
        case .manual: return model.t("수동 입력", "Manual")
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .liteLLM: return "LiteLLM"
        case .openRouter: return "OpenRouter"
        }
    }
    private func saveManual() {
        func parse(_ value: String) -> Double? { Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let first = fiveHour.trimmingCharacters(in: .whitespacesAndNewlines), second = weekly.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = parse(first), b = parse(second)
        guard (first.isEmpty || (a?.isFinite == true && (0...100).contains(a!))), (second.isEmpty || (b?.isFinite == true && (0...100).contains(b!))), a != nil || b != nil else {
            inputError = model.t("하나 이상의 사용량을 0부터 100 사이로 입력하세요.", "Enter at least one used percentage between 0 and 100."); return
        }
        do { try model.saveManual(id: profileID, fiveHour: a, weekly: b); inputError = nil } catch { inputError = error.localizedDescription }
    }
}

struct CreditUsageRows: View {
    let credits: CreditUsage
    let model: AppModel

    var body: some View {
        if let remaining = credits.remaining {
            let label = credits.scope == .account ? model.t("계정 크레딧 잔액", "Account credit balance")
                : model.t("키 한도 잔액", "Key budget remaining")
            LabeledContent(label, value: UsageFormatting.credits(remaining))
        }
        LabeledContent(credits.scope == .account ? model.t("계정 사용액", "Account spend") : model.t("키 사용액", "Key spend"),
                       value: UsageFormatting.credits(credits.used))
        if let total = credits.total {
            LabeledContent(credits.scope == .account ? model.t("총 구매 크레딧", "Total credits purchased") : model.t("키 지출 한도", "Key spending limit"),
                           value: UsageFormatting.credits(total))
        }
    }
}
