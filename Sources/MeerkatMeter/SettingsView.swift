import SwiftUI
import AppKit
import MeerkatCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selectedID: UUID?
    @State private var deleting: UUID?
    @State private var errorMessage: String?
    @State private var showGuide = false
    @State private var guideStep = 0

    private func setting<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { model.state.settings[keyPath: keyPath] }, set: { model.state.settings[keyPath: keyPath] = $0; model.save() })
    }
    private func threshold(_ index: Int) -> Binding<Double> {
        Binding(get: { model.state.settings.thresholds.indices.contains(index) ? model.state.settings.thresholds[index] : (index == 0 ? 20 : 10) }, set: { value in
            var values = model.state.settings.thresholds
            while values.count <= index { values.append(index == 0 ? 20 : 10) }
            values[index] = min(100, max(0, value)); model.state.settings.thresholds = values; model.save()
        })
    }
    var body: some View {
        NavigationSplitView {
            List(selection: $selectedID) {
                Section(model.t("프로필", "Profiles")) {
                    ForEach(model.state.profiles) { profile in
                        HStack {
                            if let mark = MenuBarServiceMark.image(for: profile.service) {
                                Image(nsImage: mark).renderingMode(.template).accessibilityHidden(true)
                            }
                            Text(profile.name).lineLimit(1)
                            Spacer()
                            if profile.showInMenuBar { Image(systemName: "menubar.rectangle").foregroundStyle(.secondary) }
                        }.tag(profile.id)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Menu {
                        ForEach(Service.allCases, id: \.self) { service in
                            Button(service.title) { model.addProfile(service: service); selectedID = model.state.profiles.last?.id }
                        }
                    } label: { Image(systemName: "plus") }
                    .help(model.t("프로필 추가", "Add profile"))
                    .accessibilityLabel(model.t("프로필 추가", "Add profile"))
                    Button { if let id = selectedID { model.moveProfile(id: id, offset: -1) } } label: { Image(systemName: "arrow.up") }.disabled(selectedID == nil).accessibilityLabel(model.t("프로필 위로 이동", "Move profile up"))
                    Button { if let id = selectedID { model.moveProfile(id: id, offset: 1) } } label: { Image(systemName: "arrow.down") }.disabled(selectedID == nil).accessibilityLabel(model.t("프로필 아래로 이동", "Move profile down"))
                    Button { deleting = selectedID } label: { Image(systemName: "minus") }.disabled(selectedID == nil).accessibilityLabel(model.t("프로필 삭제", "Delete profile"))
                    Spacer()
                }.padding(10)
            }
        } detail: {
            if let id = selectedID, model.state.profiles.contains(where: { $0.id == id }) {
                ProfileDetailView(model: model, profileID: id)
                    .id(id)
            } else {
                generalSettings
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let notice = model.notice {
                HStack(alignment: .top) { Text(notice).textSelection(.enabled); Spacer(); Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel(model.t("알림 닫기", "Dismiss notice")) }
                    .padding(10).background(.bar)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(model.t("전체 설정", "General"), systemImage: "gearshape") { selectedID = nil }
            }
        }
        .frame(minWidth: 700, minHeight: 530)
        .alert(model.t("프로필을 삭제할까요?", "Delete this profile?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(model.t("삭제", "Delete"), role: .destructive) { if let id = deleting { model.deleteProfile(id: id); if selectedID == id { selectedID = nil } }; deleting = nil }
            Button(model.t("취소", "Cancel"), role: .cancel) { deleting = nil }
        } message: {
            if let id = deleting, model.state.profiles.first(where: { $0.id == id })?.service == .claude, ClaudeBridge.isManaged(id) {
                Text(model.t("Meerkat 연동과 사용량을 삭제합니다. Claude Code의 로그인과 대화 기록은 보존합니다.", "Meerkat removes its integration and usage data. Claude Code keeps its sign-in and conversation history."))
            } else {
                Text(model.t("저장된 연결 정보와 현재 값도 삭제됩니다.", "Stored connection information and current values will also be deleted."))
            }
        }
        .alert(model.t("설정 오류", "Settings error"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) { Button("OK") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
    }
    private func openDiagnostics() {
        let directory = SharedStorage.directory.appendingPathComponent("Diagnostics", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !NSWorkspace.shared.open(directory) { errorMessage = model.t("진단 폴더를 열지 못했습니다.", "Could not open diagnostics folder.") }
        } catch { errorMessage = model.t("진단 폴더를 만들지 못했습니다.", "Could not create diagnostics folder.") }
    }
    private var generalSettings: some View {
        Form {
            if !model.state.onboardingComplete || showGuide {
                OnboardingView(model: model, selectedID: $selectedID, step: $guideStep, showGuide: $showGuide)
            } else {
                Section { Button(model.t("시작 안내 다시 보기", "Show setup guide")) { guideStep = 0; showGuide = true } }
            }
            Section(model.t("일반", "General")) {
                Picker(model.t("언어", "Language"), selection: setting(\.language)) { Text("한국어").tag("ko"); Text("English").tag("en") }
                HStack { Text(model.t("자동 갱신 주기", "Refresh interval")); Spacer(); TextField("", value: setting(\.refreshMinutes), format: .number).frame(width: 65); Text(model.t("분", "minutes")) }
                Text(model.t("최소 10분", "Minimum 10 minutes")).font(.caption).foregroundStyle(.secondary)
                Toggle(model.t("로그인 시 실행", "Launch at login"), isOn: setting(\.launchAtLogin))
                Toggle(model.t("Dock 아이콘 표시", "Show Dock icon"), isOn: setting(\.showDockIcon))
            }
            Section(model.t("알림", "Notifications")) {
                Toggle(model.t("알림 사용", "Enable notifications"), isOn: setting(\.notificationsEnabled))
                    .onChange(of: model.state.settings.notificationsEnabled) { _, enabled in if enabled { model.requestNotifications() } }
                HStack { Text(model.t("잔여량 경고 기준", "Remaining thresholds")); Spacer(); TextField("", value: threshold(0), format: .number).frame(width: 52); Text("%"); TextField("", value: threshold(1), format: .number).frame(width: 52); Text("%") }
                Text(model.t("각 기준에 도달할 때 알립니다.", "Alerts are sent when remaining usage reaches each threshold.")).font(.caption).foregroundStyle(.secondary)
            }
            if !model.pendingSessions.isEmpty {
                Section(model.t("Claude Code 세션 연결", "Connect Claude Code sessions")) {
                    Text(model.t("새 세션을 사용할 Claude 프로필에 연결하세요.", "Assign each new session to a Claude profile.")).font(.caption)
                    ForEach(model.pendingSessions, id: \.id) { session in
                        HStack {
                            VStack(alignment: .leading) { Text(String(session.id.prefix(8))).font(.system(.body, design: .monospaced)); Text(session.receivedAt, style: .time).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Menu(model.t("프로필 선택", "Choose profile")) {
                                ForEach(model.manualClaudeProfiles) { profile in
                                    Button(profile.name) { model.assignSession(sessionID: session.id, profileID: profile.id) }
                                }
                            }.disabled(model.manualClaudeProfiles.isEmpty)
                        }
                    }
                }
            }
            Section(model.t("도움말", "Help")) {
                Button(model.t("Claude Code 연동 설정", "Set up Claude Code integration")) { do { try model.installClaudeBridge() } catch { errorMessage = error.localizedDescription } }
                Button(model.t("Claude Code 연동 해제", "Remove Claude Code integration")) { do { try model.uninstallClaudeBridge() } catch { errorMessage = error.localizedDescription } }
                Text(model.t("기존 상태 표시줄 설정을 확인하고 안전하게 연결할 수 있을 때만 적용합니다.", "Existing status line settings are checked before integration is applied.")).font(.caption).foregroundStyle(.secondary)
                TextField(model.t("GitHub 저장소", "GitHub repository"), text: setting(\.githubRepository), prompt: Text("owner/repository"))
                Button(model.t("업데이트 확인", "Check for updates")) { Task { await model.checkForUpdates() } }
                Button(model.t("진단 폴더 열기", "Open diagnostics folder")) { openDiagnostics() }
                Text(model.t("진단 폴더는 이 Mac에 있습니다.", "The diagnostics folder is on this Mac.")).font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
        .onChange(of: model.state.settings.refreshMinutes) { _, value in if value < 10 { model.state.settings.refreshMinutes = 10; model.save() } }
    }
}


private struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @Binding var selectedID: UUID?
    @Binding var step: Int
    @Binding var showGuide: Bool

    private func visibility(_ id: UUID) -> Binding<Bool> {
        Binding(get: { model.state.profiles.first(where: { $0.id == id })?.showInMenuBar ?? false }, set: { value in
            guard let index = model.state.profiles.firstIndex(where: { $0.id == id }) else { return }
            model.state.profiles[index].showInMenuBar = value
            model.save()
        })
    }
    var body: some View {
        Section(model.t("시작 안내", "Setup guide")) {
            Text(model.t("단계 \(step + 1) / 3", "Step \(step + 1) / 3")).font(.caption).foregroundStyle(.secondary)
            if step == 0 {
                Text(model.t("서비스를 선택해 프로필을 추가하세요.", "Choose a service to add a profile."))
                HStack {
                    ForEach(Service.allCases, id: \.self) { service in
                        Button(model.t("\(service.title) 추가", "Add \(service.title)")) { model.addProfile(service: service) }
                    }
                }
                if !model.state.profiles.isEmpty { Text(model.t("프로필 \(model.state.profiles.count)개", "\(model.state.profiles.count) profiles")).font(.caption).foregroundStyle(.secondary) }
            } else if step == 1 {
                Text(model.t("프로필을 열어 Claude 또는 Codex에 로그인하거나 LiteLLM 발급 키를 입력하세요.", "Open a profile to sign in to Claude or Codex, or enter your LiteLLM key."))
                ForEach(model.state.profiles) { profile in
                    Button(model.t("\(profile.name) 연결하기", "Connect \(profile.name)")) { selectedID = profile.id }
                }
                Text(model.t("프로필 설정 후 전체 설정으로 돌아오세요. 나중에 연결해도 됩니다.", "Return to General after configuring a profile. You can also connect later.")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(model.t("상태바에 표시할 프로필을 선택하세요.", "Choose which profiles appear in the menu bar."))
                ForEach(model.state.profiles) { profile in Toggle(profile.name, isOn: visibility(profile.id)) }
                Text(model.t("알림을 켜면 사용량이 기준에 도달했을 때 알려줍니다.", "When notifications are enabled, you can be alerted when usage reaches a threshold.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if step > 0 { Button(model.t("이전", "Back")) { step -= 1 } }
                Spacer()
                if step < 2 {
                    Button(model.t("다음", "Next")) { step += 1 }.disabled(step == 0 && model.state.profiles.isEmpty)
                } else {
                    Button(model.t("완료", "Done")) {
                        model.state.onboardingComplete = true
                        model.save()
                        if model.state.settings.notificationsEnabled { model.requestNotifications() }
                        showGuide = false
                        step = 0
                    }
                }
            }
        }
    }
}
