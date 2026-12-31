import AppKit
import Observation
import SwiftUI

enum IconStyle: String, Codable, CaseIterable, Identifiable {
    case ring, pie, symbol
    var id: Self { self }
    var label: String { switch self { case .ring: "Progress ring"; case .pie: "Filling pie"; case .symbol: "Symbol" } }
}

enum IconText: String, Codable, CaseIterable, Identifiable {
    case none, count, percent, elapsed, remaining, repo, step
    var id: Self { self }
    var label: String {
        switch self {
        case .none: "Nothing"
        case .count: "Number of active runs"
        case .percent: "Percent done"
        case .elapsed: "Time elapsed"
        case .remaining: "Time left"
        case .repo: "Repository and percent"
        case .step: "Current step"
        }
    }
}

enum ResultHold: String, Codable, CaseIterable, Identifiable {
    case always, untilViewed, minutes5, hour
    var id: Self { self }
    var label: String {
        switch self {
        case .always: "Until the next run"
        case .untilViewed: "Until I open the list"
        case .minutes5: "For 5 minutes"
        case .hour: "For 1 hour"
        }
    }
}

enum GlassLook: String, Codable, CaseIterable, Identifiable {
    case regular, clear
    var id: Self { self }
    var label: String { self == .regular ? "Regular" : "Clear" }
}

enum Grouping: String, Codable, CaseIterable, Identifiable {
    case status, repo
    var id: Self { self }
    var label: String { self == .status ? "Status" : "Repository" }
}

enum RepoMode: String, Codable, CaseIterable, Identifiable {
    case automatic, selected
    var id: Self { self }
    var label: String { self == .automatic ? "Most recently pushed" : "Only the ones I pick" }
}

enum AuthMode: String, Codable, CaseIterable, Identifiable {
    case cli, token
    var id: Self { self }
    var label: String { self == .cli ? "GitHub CLI login" : "Personal access token" }
}

struct Preferences: Codable, Equatable {
    // Menu bar
    var iconStyle = IconStyle.ring
    var iconText = IconText.percent
    var colorIcon = true
    var animateIcon = true
    var hold = ResultHold.always
    var failureBadge = true
    var runningColor = "#0A84FF"
    var successColor = "#30D158"
    var failureColor = "#FF453A"
    // Panel
    var glass = GlassLook.regular
    var tintGlass = false
    var panelWidth = 400.0
    var panelMaxHeight = 620.0
    var grouping = Grouping.status
    var showBranch = true
    var showActor = false
    var showEvent = false
    var showCommit = false
    var showStartTime = true
    var maxFinished = 15
    var historyDays = 7
    // Repositories
    var repoMode = RepoMode.automatic
    var automaticCount = 20
    var pickedRepos: Set<String> = []
    var hiddenRepos: Set<String> = []
    var onlyMine = false
    // Updates
    var activeInterval = 5.0
    var idleInterval = 30.0
    // Notifications
    var notifyFailure = true
    var notifySuccess = false
    var notifyStart = false
    var notifySound = true
    // Account
    var authMode = AuthMode.cli
}

@Observable
final class Settings {
    private static let key = "preferences"

    var prefs: Preferences {
        didSet {
            guard prefs != oldValue, let data = try? JSONEncoder().encode(prefs) else { return }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    init() { prefs = Self.load() }

    /// Stored values are laid over the defaults, so a preference added in an update does not reset the rest.
    private static func load() -> Preferences {
        let defaults = Preferences()
        guard let stored = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONSerialization.jsonObject(with: stored) as? [String: Any],
              let base = try? JSONEncoder().encode(defaults),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return defaults }
        merged.merge(saved) { $1 }
        guard let data = try? JSONSerialization.data(withJSONObject: merged) else { return defaults }
        return (try? JSONDecoder().decode(Preferences.self, from: data)) ?? defaults
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0x0A84FF
        self.init(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var hex: String {
        guard let c = usingColorSpace(.sRGB) else { return "#0A84FF" }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

extension Color {
    init(hex: String) { self.init(nsColor: NSColor(hex: hex)) }
}
