import AppKit
import LinkRouterCore

struct ScriptError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to browsers with AppleScript, the only public way to address one specific window.
@MainActor
enum BrowserBridge {
    static func appURL(_ browser: Browser) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID)
    }

    static func isRunning(_ browser: Browser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).isEmpty
    }

    /// Shows the macOS Automation prompt if it hasn't been answered. Runs off the main thread because it blocks.
    static func requestPermission(_ browser: Browser) async -> Bool {
        let bundleID = browser.bundleID
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
                let status = withExtendedLifetime(target) {
                    AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                }
                continuation.resume(returning: status == noErr)
            }
        }
    }

    /// Open windows, front to back.
    static func windows(of browser: Browser) throws -> [BrowserWindow] {
        guard isRunning(browser) else { return [] }
        let result = try run(browser == .chrome ? chromeListScript : safariListScript)
        return items(result).compactMap { row in
            let fields = items(row)
            guard fields.count == 5 else { return nil }
            let tabs = items(fields[4]).compactMap(\.stringValue).filter { $0.contains(":") }
            return BrowserWindow(browser: browser,
                                 windowID: fields[0].stringValue ?? "",
                                 givenName: fields[1].stringValue ?? "",
                                 title: fields[2].stringValue ?? "",
                                 isPrivate: fields[3].stringValue == "incognito",
                                 tabURLs: tabs)
        }
    }

    static func open(_ url: URL, in window: BrowserWindow) throws {
        let address = quoted(url.absoluteString)
        let addTab: String
        let unminimize: String
        switch window.browser {
        case .chrome:
            addTab = "make new tab at end of tabs of w with properties {URL:\(address)}"
            unminimize = "set minimized of w to false"
        case .safari:
            addTab = "tell w to set current tab to (make new tab with properties {URL:\(address)})"
            unminimize = "set miniaturized of w to false"
        }
        // `w` refers to a position, so reordering has to be the last thing done to it.
        let result = try run("""
        with timeout of 8 seconds
            tell application id "\(window.browser.bundleID)"
                repeat with w in windows
                    if ((id of w) as text) is \(quoted(window.windowID)) then
                        \(addTab)
                        try
                            \(unminimize)
                        end try
                        set index of w to 1
                        activate
                        return "ok"
                    end if
                end repeat
            end tell
        end timeout
        return "missing"
        """)
        if result.stringValue != "ok" { throw ScriptError(message: "That window has been closed.") }
    }

    static func openInNewWindow(_ url: URL, _ browser: Browser) async throws {
        // A browser that isn't running makes its own window when it launches.
        guard isRunning(browser) else { return try await openInFront(url, browser) }
        let address = quoted(url.absoluteString)
        let body = browser == .chrome
            ? "set w to make new window\nset URL of active tab of w to \(address)"
            : "make new document with properties {URL:\(address)}"
        try run("""
        with timeout of 8 seconds
            tell application id "\(browser.bundleID)"
                \(body)
                activate
            end tell
        end timeout
        """)
    }

    /// Hands the link to the browser directly. Needs no Automation permission.
    static func openInFront(_ url: URL, _ browser: Browser) async throws {
        guard let app = appURL(browser) else { throw ScriptError(message: "\(browser.displayName) isn't installed.") }
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app,
                                              configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - Scripts

    private static let chromeListScript = """
    with timeout of 5 seconds
        tell application id "com.google.Chrome"
            set out to {}
            repeat with w in windows
                try
                    set end of out to {(id of w) as text, given name of w, name of w, mode of w, URL of tabs of w}
                end try
            end repeat
            return out
        end tell
    end timeout
    """

    // Safari also reports windows without tabs, such as Settings; the `try` skips those.
    private static let safariListScript = """
    with timeout of 5 seconds
        tell application id "com.apple.Safari"
            set out to {}
            repeat with w in windows
                try
                    if (count of tabs of w) > 0 then
                        set end of out to {(id of w) as text, "", name of w, "normal", URL of tabs of w}
                    end if
                end try
            end repeat
            return out
        end tell
    end timeout
    """

    @discardableResult
    private static func run(_ source: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else { throw ScriptError(message: "Invalid script.") }
        var info: NSDictionary?
        let result = script.executeAndReturnError(&info)
        if let info {
            throw ScriptError(message: info[NSAppleScript.errorMessage] as? String ?? "The browser didn't respond.")
        }
        return result
    }

    private static func items(_ list: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0) }
    }

    private static func quoted(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
