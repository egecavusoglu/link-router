import Foundation

public enum Browser: String, Codable, CaseIterable, Identifiable, Sendable {
    case chrome, safari

    public var id: String { rawValue }

    public var bundleID: String {
        switch self {
        case .chrome: return "com.google.Chrome"
        case .safari: return "com.apple.Safari"
        }
    }

    public var displayName: String {
        switch self {
        case .chrome: return "Chrome"
        case .safari: return "Safari"
        }
    }
}

/// A snapshot of one open browser window. Window IDs only last until the browser quits.
public struct BrowserWindow: Identifiable, Equatable, Sendable {
    public let browser: Browser
    public let windowID: String
    /// Set by the user in Chrome via Window > Name Window. Empty otherwise.
    public let givenName: String
    public let title: String
    public let isPrivate: Bool
    public let tabURLs: [String]

    public var id: String { "\(browser.rawValue):\(windowID)" }
    public var label: String { givenName.isEmpty ? title : givenName }

    public init(browser: Browser, windowID: String, givenName: String = "", title: String,
                isPrivate: Bool = false, tabURLs: [String]) {
        self.browser = browser
        self.windowID = windowID
        self.givenName = givenName
        self.title = title
        self.isPrivate = isPrivate
        self.tabURLs = tabURLs
    }
}

public enum WindowMatch: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The window has a tab whose address matches `matchValue`.
    case hasTab
    /// The window's given name equals `matchValue` (Chrome only).
    case named
    case front
    case new

    public var id: String { rawValue }
    public var needsValue: Bool { self == .hasTab || self == .named }
}

public struct Rule: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var enabled: Bool
    /// Empty means any address.
    public var urlPattern: String
    /// Bundle ID of the app the link was clicked in. Empty means any app.
    public var sourceApp: String
    public var browser: Browser
    public var match: WindowMatch
    public var matchValue: String

    public init(id: UUID = UUID(), enabled: Bool = true, urlPattern: String = "", sourceApp: String = "",
                browser: Browser = .chrome, match: WindowMatch = .hasTab, matchValue: String = "") {
        self.id = id
        self.enabled = enabled
        self.urlPattern = urlPattern
        self.sourceApp = sourceApp
        self.browser = browser
        self.match = match
        self.matchValue = matchValue
    }

    /// A rule with no conditions would swallow every link, so it is treated as unfinished.
    public var isComplete: Bool {
        let hasCondition = !urlPattern.trimmed.isEmpty || !sourceApp.isEmpty
        return hasCondition && (!match.needsValue || !matchValue.trimmed.isEmpty)
    }
}

public enum Fallback: String, Codable, CaseIterable, Identifiable, Sendable {
    case ask, chromeFront, safariFront
    public var id: String { rawValue }
}

public struct Config: Codable, Equatable, Sendable {
    public var rules: [Rule]
    public var fallback: Fallback

    public init(rules: [Rule] = [], fallback: Fallback = .ask) {
        self.rules = rules
        self.fallback = fallback
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
