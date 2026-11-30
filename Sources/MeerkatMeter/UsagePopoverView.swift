import SwiftUI
import MeerkatCore

struct UsagePopoverView: View {
    @ObservedObject var model: AppModel
    let profileID: UUID

    private var profile: Profile? { model.state.profiles.first { $0.id == profileID } }
    private func windowName(_ window: UsageWindow) -> String {
        let key = window.id.lowercased()
        let name = window.name.lowercased()
        if key.contains("five") || name == "5h" || name.contains("5 hour") { return model.t("5시간", "5 hours") }
        if key.contains("seven") || name == "weekly" || name == "7d" { return model.t("주간", "Weekly") }
        return window.name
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
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let profile {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name).font(.headline)
                        Text(profile.service.title).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await model.refresh(id: profileID) }
                    } label: {
                        if model.refreshing.contains(profileID) { ProgressView().controlSize(.small) }
                        else { Label(model.t("갱신", "Refresh"), systemImage: "arrow.clockwise") }
                    }
                    .disabled(model.refreshing.contains(profileID))
                    .accessibilityLabel(model.t("이 프로필 갱신", "Refresh this profile"))
                }
                if let snapshot = profile.snapshot {
                    Text(profile.showRemaining ? model.t("잔여량", "Remaining") : model.t("사용량", "Used"))
                        .font(.subheadline.weight(.medium))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if let credits = snapshot.creditUsage {
                                CreditUsageRows(credits: credits, model: model)
                            }
                            ForEach(snapshot.windows) { window in
                                let value = profile.showRemaining ? window.remaining : window.usedPercent
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack { Text(windowName(window)); Spacer(); Text(UsageFormatting.percent(value)).monospacedDigit() }
                                    ProgressView(value: max(0, min(100, value)), total: 100)
                                        .accessibilityLabel(windowName(window))
                                        .accessibilityValue(UsageFormatting.percent(value))
                                    if let reset = window.resetsAt {
                                        HStack { Text(model.t("초기화", "Resets")); Spacer(); Text(reset, format: .dateTime.year().month().day().hour().minute()) }
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if snapshot.windows.isEmpty && snapshot.creditUsage == nil { Text(model.t("표시할 한도가 없습니다.", "No limits available.")).foregroundStyle(.secondary) }
                        }
                    }.frame(maxHeight: 250)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(model.t("출처", "Source")); Spacer(); Text(sourceName(snapshot.source)) }
                        HStack { Text(model.t("마지막 성공 갱신", "Last successful update")); Spacer(); Text(snapshot.fetchedAt, format: .dateTime.year().month().day().hour().minute()) }
                    }.font(.caption).foregroundStyle(.secondary)
                    if UsageFormatting.isStale(snapshot, settings: model.state.settings) {
                        Label(model.t("오래된 값입니다.", "This value is stale."), systemImage: "clock.badge.exclamationmark").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    if profile.service == .claude {
                        Text(model.t("Claude Code에서 받은 사용량이 없습니다.", "No usage received from Claude Code yet."))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(model.t("아직 사용량이 없습니다.", "No usage data yet.")).foregroundStyle(.secondary)
                    }
                }
                if let error = profile.error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                }
                if profile.service == .claude {
                    if ClaudeBridge.isManaged(profileID) {
                        Button(model.t("Claude Code 열기", "Open Claude Code")) { Task { await model.openClaude(id: profileID) } }
                            .disabled(model.launchingClaude.contains(profileID))
                    } else if !model.pendingSessions.isEmpty {
                        Label(model.t("새 Claude Code 세션을 설정에서 프로필에 연결하세요.", "Assign new Claude Code sessions to a profile in Settings."), systemImage: "person.crop.circle.badge.questionmark")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(model.t("프로필을 찾을 수 없습니다.", "Profile not found.")).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .frame(maxHeight: 500, alignment: .top)
    }
}
