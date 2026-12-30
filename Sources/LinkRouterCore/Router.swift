import Foundation

public enum Decision: Equatable, Sendable {
    case window(BrowserWindow)
    case front(Browser)
    case new(Browser)
    /// Show the picker. `missed` is the rule that applied but had no matching window open.
    case ask(missed: Rule?)
}

public enum Router {
    /// `windows` must be ordered front to back; the frontmost match wins.
    public static func decide(url: URL, sourceApp: String?, config: Config, windows: [BrowserWindow]) -> Decision {
        guard let rule = matchingRule(url: url, sourceApp: sourceApp, config: config) else {
            switch config.fallback {
            case .ask: return .ask(missed: nil)
            case .chromeFront: return .front(.chrome)
            case .safariFront: return .front(.safari)
            }
        }
        switch rule.match {
        case .front: return .front(rule.browser)
        case .new: return .new(rule.browser)
        case .hasTab, .named:
            let hit = windows.first { $0.browser == rule.browser && !$0.isPrivate && matches($0, rule) }
            return hit.map(Decision.window) ?? .ask(missed: rule)
        }
    }

    public static func matchingRule(url: URL, sourceApp: String?, config: Config) -> Rule? {
        config.rules.first { rule in
            guard rule.enabled, rule.isComplete else { return false }
            if !rule.sourceApp.isEmpty, rule.sourceApp.lowercased() != sourceApp?.lowercased() { return false }
            let pattern = rule.urlPattern.trimmed
            return pattern.isEmpty || URLPattern.matches(pattern, url: url)
        }
    }

    private static func matches(_ window: BrowserWindow, _ rule: Rule) -> Bool {
        let value = rule.matchValue.trimmed
        switch rule.match {
        case .named:
            return window.givenName.trimmed.lowercased() == value.lowercased()
        case .hasTab:
            return window.tabURLs.contains { tab in
                URL(string: tab).map { URLPattern.matches(value, url: $0) } ?? false
            }
        case .front, .new:
            return false
        }
    }
}

/// `github.com` matches that host and its subdomains. `github.com/acme` also needs that path.
/// `*` is a wildcard over host + path, e.g. `*.notion.site/*`.
public enum URLPattern {
    public static func matches(_ rawPattern: String, url: URL) -> Bool {
        var pattern = rawPattern.trimmed.lowercased()
        if let scheme = pattern.range(of: "://") { pattern = String(pattern[scheme.upperBound...]) }
        while pattern.hasSuffix("/") { pattern.removeLast() }
        guard !pattern.isEmpty, let host = url.host?.lowercased() else { return false }

        let path = url.path.lowercased()
        let pieces = pattern.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let patternHost = String(pieces[0])
        let hostPort = url.port.map { "\(host):\($0)" } ?? host
        let subject = patternHost.contains(":") ? hostPort : host

        if pattern.contains("*") {
            return wildcard(pattern, matches: subject + path)
        }
        guard subject == patternHost || subject.hasSuffix("." + patternHost) else { return false }
        guard pieces.count == 2 else { return true }
        let wanted = "/" + pieces[1]
        return path == wanted || path.hasPrefix(wanted + "/")
    }

    private static func wildcard(_ pattern: String, matches subject: String) -> Bool {
        let regex = "^" + pattern.components(separatedBy: "*")
            .map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: ".*") + "$"
        return subject.range(of: regex, options: .regularExpression) != nil
    }
}
