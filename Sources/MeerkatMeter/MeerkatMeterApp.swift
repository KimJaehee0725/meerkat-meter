import AppKit
import SwiftUI
import MeerkatCore

@main struct MeerkatMeterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(delegate.model.t("설정…", "Settings…")) { delegate.openSettings() }.keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var items: [UUID: NSStatusItem] = [:]
    private var fallback: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var popover: NSPopover?
    private var refreshTimer: Timer?
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { openSettings(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { await model.stopAll(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onChange = { [weak self] in self?.rebuildStatusItems() }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(widgetRefresh(_:)), name: NSNotification.Name("dev.meerkatmeter.refresh"), object: nil)
        model.start()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.updateStatusTitles() } }
        if !model.state.onboardingComplete || CommandLine.arguments.contains("--settings") { openSettings() }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "meerkatmeter" {
            if url.host == "refresh" {
                let ids = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "ids" })?.value
                if let ids { for value in ids.split(separator: ",") { if let id = UUID(uuidString: String(value)) { Task { await model.refresh(id: id) } } } }
                else { Task { await model.refresh(id: nil) } }
            } else { openSettings() }
        }
    }
    @objc private func widgetRefresh(_ note: Notification) {
        let ids = (note.userInfo?["ids"] as? String)?.split(separator: ",").compactMap { UUID(uuidString: String($0)) } ?? []
        Task { if ids.isEmpty { await model.refresh(id: nil) } else { for id in ids { await model.refresh(id: id) } } }
    }
    private func rebuildStatusItems() {
        let profiles = model.state.profiles.filter(\.showInMenuBar)
        let order = profiles.map(\.id)
        if order != cachedOrder {
            items.values.forEach { NSStatusBar.system.removeStatusItem($0) }; items.removeAll()
            for profile in profiles.reversed() {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.button?.target = self; item.button?.action = #selector(clicked(_:)); item.button?.identifier = NSUserInterfaceItemIdentifier(profile.id.uuidString)
                items[profile.id] = item
            }
            cachedOrder = order
        }
        if profiles.isEmpty && fallback == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let imageURL = Bundle.main.url(forResource: "StatusMark", withExtension: "png"), let image = NSImage(contentsOf: imageURL) {
                image.size = NSSize(width: 24, height: 18); image.isTemplate = true; item.button?.image = image
            } else { item.button?.title = "MM" }
            item.button?.target = self; item.button?.action = #selector(openFallback(_:)); item.button?.setAccessibilityLabel("Meerkat Meter")
            fallback = item
        } else if !profiles.isEmpty, let item = fallback { NSStatusBar.system.removeStatusItem(item); fallback = nil }
        updateStatusTitles()
    }
    private var cachedOrder: [UUID] = []
    private func updateStatusTitles() {
        for profile in model.state.profiles {
            guard let item = items[profile.id], let button = item.button else { continue }
            let stale = profile.snapshot.map { UsageFormatting.isStale($0, settings: model.state.settings) } ?? false
            let needsClaudeAssignment = profile.service == .claude && !model.pendingSessions.isEmpty && !ClaudeBridge.isManaged(profile.id)
            var text = ""
            var details = [profile.name]
            if profile.name != profile.service.title { details.append(profile.service.title) }
            let image = MenuBarServiceMark.image(for: profile.service)
            switch MenuBarUsage.presentation(for: profile) {
            case .mark:
                details.append(model.t("표시할 사용량이 없습니다.", "No usage available for the menu bar."))
            case let .percentage(value):
                text = UsageFormatting.percent(value)
                if profile.service == .liteLLM {
                    details.append(profile.showRemaining
                        ? model.t("공유 풀 잔여량 \(text)", "Shared pool remaining \(text)")
                        : model.t("공유 풀 사용량 \(text)", "Shared pool used \(text)"))
                } else {
                    details.append(profile.showRemaining
                        ? model.t("5시간 잔여량 \(text)", "5-hour remaining \(text)")
                        : model.t("5시간 사용량 \(text)", "5-hour used \(text)"))
                }
            case let .exhausted(windows):
                text = "!"
                let names = windows.map(\.name).joined(separator: ", ")
                details.append(model.t("\(names) 한도 소진", "\(names) limit exhausted"))
            case let .credits(amount):
                text = UsageFormatting.credits(amount)
                if let credits = profile.snapshot?.creditUsage {
                    let remaining = credits.showsRemaining(profile.showRemaining)
                    let label = credits.scope == .account
                        ? (remaining ? model.t("계정 크레딧 잔액", "Account credit balance") : model.t("계정 사용액", "Account spend"))
                        : (remaining ? model.t("키 한도 잔액", "Key budget remaining") : model.t("키 사용액", "Key spend"))
                    details.append("\(label) \(text)")
                }
            }
            if needsClaudeAssignment {
                details.append(model.t("설정에서 새 Claude Code 세션의 프로필을 선택하세요.", "Assign new Claude Code sessions in Settings."))
            }
            if let error = profile.error { details.append(error) }
            if stale { details.append(model.t("오래된 값", "Outdated")) }
            button.image = image
            button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
            button.contentTintColor = nil
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            button.title = text
            button.toolTip = details.joined(separator: ", ")
            button.setAccessibilityLabel(details.joined(separator: ", "))
            if !item.isVisible {
                model.notice = model.t("상태바 공간이 부족합니다. 일부 프로필을 숨겨주세요.", "Menu bar space is limited. Hide some profiles to make room.")
            }
        }
    }
    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        popover?.close()
        let content = VStack(spacing: 0) {
            UsagePopoverView(model: model, profileID: id)
            Divider()
            HStack {
                Button(model.t("설정", "Settings")) { self.popover?.close(); self.openSettings() }
                Spacer()
                Button(model.t("전체 갱신", "Refresh all")) { Task { await self.model.refresh(id: nil) } }
                Button(model.t("종료", "Quit")) { NSApp.terminate(nil) }
            }.padding(12)
        }
        let p = NSPopover(); p.behavior = .transient; p.contentViewController = NSHostingController(rootView: content); p.contentSize = NSSize(width: 350, height: 350)
        p.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY); popover = p
    }
    @objc private func openFallback(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: model.t("설정", "Settings"), action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: model.t("전체 갱신", "Refresh all"), action: #selector(refreshAll), keyEquivalent: "r").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: model.t("종료", "Quit"), action: #selector(quit), keyEquivalent: "q").target = self
        fallback?.menu = menu; sender.performClick(nil); fallback?.menu = nil
    }
    @objc private func refreshAll() { Task { await model.refresh(id: nil) } }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 650), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Meerkat Meter"; window.contentViewController = NSHostingController(rootView: SettingsView(model: model)); window.center(); window.isReleasedWhenClosed = false
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
}
