import AppKit
import MeerkatCore

enum MenuBarServiceMark {
    static func image(for service: Service) -> NSImage? {
        let mark: (resource: String, fallback: String)
        switch service {
        case .claude: mark = ("Claude", "asterisk")
        case .codex: mark = ("Codex", "terminal")
        case .liteLLM: mark = ("LiteLLM", "point.3.connected.trianglepath.dotted")
        case .openRouter: mark = ("OpenRouter", "arrow.triangle.branch")
        }

        if let url = Bundle.main.url(forResource: mark.resource, withExtension: "png", subdirectory: "MenuBarMarks"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 15, height: 15)
            image.isTemplate = true
            return image
        }

        let fallback = NSImage(systemSymbolName: mark.fallback, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        fallback?.isTemplate = true
        return fallback
    }
}
