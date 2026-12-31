import AppKit
import SwiftUI
import LinkRouterCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let shared = AppDelegate()

    private struct Link {
        let url: URL
        let sourceApp: String?
        let forcePicker: Bool
    }

    private let store = ConfigStore()
    private var queue: [Link] = []
    private var isRouting = false
    private var picker: PickerPanel?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    // MARK: - Launch

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Registered here so the link that launched the app isn't missed.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Link Router")
        let menu = NSMenu()
        menu.addItem(withTitle: "About Link Router", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Rules and Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Link Router", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item

        if !DefaultBrowser.isLinkRouter { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: - Incoming links

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        let sender = pid > 0 ? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier : nil
        enqueue(url, sourceApp: sender ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    /// HTML files opened from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            enqueue(url, sourceApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        }
    }

    private func enqueue(_ url: URL, sourceApp: String?) {
        queue.append(Link(url: url, sourceApp: sourceApp, forcePicker: NSEvent.modifierFlags.contains(.option)))
        if let picker {
            // The open picker may be behind something; show that it's holding up this link.
            picker.model.waiting = queue.count
            picker.makeKeyAndOrderFront(nil)
        }
        routeNext()
    }

    private func routeNext() {
        guard !isRouting, !queue.isEmpty else { return }
        isRouting = true
        let link = queue.removeFirst()
        Task {
            await route(link)
            isRouting = false
            routeNext()
        }
    }

    private func route(_ link: Link) async {
        var problems: [String] = []
        var windows: [BrowserWindow] = []

        // Listing windows is only needed when a window has to be found or shown.
        let quick = Router.decide(url: link.url, sourceApp: link.sourceApp, config: store.config, windows: [])
        var needsWindows = link.forcePicker
        if case .ask = quick { needsWindows = true }
        if needsWindows {
            for browser in Browser.allCases where BrowserBridge.isRunning(browser) {
                guard await BrowserBridge.requestPermission(browser) else {
                    problems.append("Can't see \(browser.displayName) windows. Allow it in System Settings > Privacy & Security > Automation.")
                    continue
                }
                do {
                    windows += try BrowserBridge.windows(of: browser)
                } catch {
                    problems.append("\(browser.displayName): \(error.localizedDescription)")
                }
            }
        }

        var decision = Router.decide(url: link.url, sourceApp: link.sourceApp, config: store.config, windows: windows)
        if link.forcePicker { decision = .ask(missed: nil) }

        do {
            switch decision {
            case .window(let window): try BrowserBridge.open(link.url, in: window)
            case .front(let browser): try await BrowserBridge.openInFront(link.url, browser)
            case .new(let browser): try await openNew(link.url, browser)
            case .ask(let missed):
                if let missed { problems.append("No open window matches “\(missed.matchValue)”.") }
                try await ask(link, windows: windows, problems: problems)
            }
        } catch {
            await openAnywhere(link.url, after: error)
        }
    }

    private func openNew(_ url: URL, _ browser: Browser) async throws {
        if BrowserBridge.isRunning(browser), await !BrowserBridge.requestPermission(browser) {
            return try await BrowserBridge.openInFront(url, browser)
        }
        try await BrowserBridge.openInNewWindow(url, browser)
    }

    private func ask(_ link: Link, windows: [BrowserWindow], problems: [String]) async throws {
        let choices = windows.map(PickerChoice.window)
            + Browser.allCases.filter { BrowserBridge.appURL($0) != nil }.map(PickerChoice.new)
        let note = problems.isEmpty ? nil : problems.joined(separator: "\n")
        let model = PickerModel(url: link.url, note: note, choices: choices)
        model.waiting = queue.count

        let (choice, remember) = await withCheckedContinuation { (done: CheckedContinuation<(PickerChoice?, Bool), Never>) in
            let panel = PickerPanel(model: model) { done.resume(returning: ($0, $1)) }
            picker = panel
            panel.showCentered()
        }
        picker = nil
        guard let choice else { return }

        switch choice {
        case .window(let window): try BrowserBridge.open(link.url, in: window)
        case .new(let browser): try await openNew(link.url, browser)
        }
        if remember { addRule(for: link.url, choice: choice) }
    }

    /// A routing failure must never lose the link.
    private func openAnywhere(_ url: URL, after error: Error) async {
        store.lastError = error.localizedDescription
        for browser in Browser.allCases where BrowserBridge.appURL(browser) != nil {
            if (try? await BrowserBridge.openInFront(url, browser)) != nil { return }
        }
    }

    private func addRule(for url: URL, choice: PickerChoice) {
        guard let host = url.host else { return }
        var rule = Rule(urlPattern: host, browser: choice.browser)
        var needsReview = false
        switch choice {
        case .new:
            rule.match = .new
        case .window(let window) where !window.givenName.isEmpty:
            rule.match = .named
            rule.matchValue = window.givenName
        case .window(let window):
            // Without a name, recognise the window by a site it has open. That's a guess, so show it.
            rule.match = .hasTab
            rule.matchValue = window.tabURLs.lazy.compactMap { URL(string: $0)?.host }.first { $0 != host } ?? host
            needsReview = true
        }
        store.config.rules.removeAll { $0.urlPattern == host && $0.sourceApp.isEmpty }
        store.config.rules.insert(rule, at: 0)
        if needsReview { showSettings() }
    }

    // MARK: - Windows and menus

    /// The standard panel adds the icon, name, version and copyright from Info.plist.
    @objc private func showAbout() {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.paragraphSpacing = 4
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: centered,
        ]
        let credits = NSMutableAttributedString(string: "Opens links in the browser window you choose.\nDeveloped by ", attributes: base)
        func append(_ text: String, link: String? = nil) {
            var attributes = base
            if let link { attributes[.link] = URL(string: link) }
            credits.append(NSAttributedString(string: text, attributes: attributes))
        }
        let repo = "https://github.com/egecavusoglu/link-router"
        append("Ege Cavusoglu", link: "https://github.com/egecavusoglu")
        append("\n")
        append("Source code", link: repo)
        append("  ·  ")
        append("Releases", link: repo + "/releases")
        append("  ·  ")
        append("Report a problem", link: repo + "/issues")

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Link Router"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(store: store))
            window.setContentSize(NSSize(width: 640, height: 560))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Menu bar apps have no visible menu, but text fields still need these for ⌘C, ⌘V and so on.
    private func makeMainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

@MainActor
enum DefaultBrowser {
    static var isLinkRouter: Bool {
        guard let probe = URL(string: "https://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS asks the user to confirm.
    static func claim() async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
    }
}
