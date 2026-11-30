import Foundation

public enum MenuBarUsagePresentation: Equatable {
    case mark
    case percentage(Double)
    case credits(Double)
    case exhausted([UsageWindow])
}

public enum MenuBarUsage {
    public static func presentation(for profile: Profile) -> MenuBarUsagePresentation {
        let windows = (profile.snapshot?.windows ?? []).filter { $0.usedPercent.isFinite && $0.usedPercent >= 0 }
        let exhausted = windows.filter { window in
            guard window.usedPercent >= 100 else { return false }
            let period = period(of: window)
            return period == .weekly || period == .monthly
        }
        if !exhausted.isEmpty { return .exhausted(exhausted) }
        if let credits = profile.snapshot?.creditUsage {
            return .credits(credits.displayAmount(showRemaining: profile.showRemaining))
        }

        let fiveHour = windows.filter { period(of: $0) == .fiveHour }.max { $0.usedPercent < $1.usedPercent }
        let displayWindow = fiveHour ?? (profile.service == .liteLLM ? sharedPoolWindow(windows) : nil)
        guard let displayWindow else { return .mark }
        return .percentage(profile.showRemaining ? displayWindow.remaining : displayWindow.usedPercent)
    }

    private static func sharedPoolWindow(_ windows: [UsageWindow]) -> UsageWindow? {
        windows.filter { $0.id == "shared_pool" || $0.id.hasPrefix("shared_pool.") }
            .max { $0.usedPercent < $1.usedPercent }
    }

    private enum Period { case fiveHour, weekly, monthly }

    private static func period(of window: UsageWindow) -> Period? {
        if let minutes = window.durationMinutes { return period(minutes: minutes) }

        // Older snapshots store the duration in the label, including a model prefix.
        let name = window.name.lowercased().split { !$0.isLetter && !$0.isNumber }
        if name.last == "min", name.count >= 2, let minutes = Int(name[name.count - 2]) {
            return period(minutes: minutes)
        }
        switch name.last {
        case "5h": return .fiveHour
        case "7d", "168h": return .weekly
        case "28d", "29d", "30d", "31d": return .monthly
        default: break
        }
        let tokens = window.id.lowercased().split { !$0.isLetter && !$0.isNumber } + name
        if tokens.contains(where: { ["7d", "168h", "week", "weekly", "주간"].contains($0) })
            || containsPair("seven", "day", in: tokens) { return .weekly }
        if tokens.contains(where: { ["28d", "29d", "30d", "31d", "month", "monthly", "월간"].contains($0) })
            || containsPair("30", "day", in: tokens) { return .monthly }
        if tokens.contains(where: { ["5h", "5시간"].contains($0) })
            || containsPair("five", "hour", in: tokens)
            || containsPair("5", "hour", in: tokens)
            || containsPair("5", "hours", in: tokens) { return .fiveHour }
        return nil
    }

    private static func period(minutes: Int) -> Period? {
        switch minutes {
        case 300: return .fiveHour
        case 10_080: return .weekly
        case 40_320, 41_760, 43_200, 44_640: return .monthly
        default: return nil
        }
    }

    private static func containsPair(_ first: Substring, _ second: Substring, in tokens: [Substring]) -> Bool {
        zip(tokens, tokens.dropFirst()).contains { $0 == first && $1 == second }
    }
}
