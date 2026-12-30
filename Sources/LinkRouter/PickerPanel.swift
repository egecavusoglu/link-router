import AppKit
import SwiftUI
import LinkRouterCore

enum PickerChoice {
    case window(BrowserWindow)
    case new(Browser)

    var browser: Browser {
        switch self {
        case .window(let window): return window.browser
        case .new(let browser): return browser
        }
    }

    var title: String {
        switch self {
        case .window(let window): return window.label.isEmpty ? "Untitled window" : window.label
        case .new(let browser): return "New \(browser.displayName) window"
        }
    }

    var detail: String? {
        guard case .window(let window) = self else { return nil }
        var hosts: [String] = []
        for tab in window.tabURLs {
            if let host = URL(string: tab)?.host, !hosts.contains(host) { hosts.append(host) }
        }
        let count = window.tabURLs.count == 1 ? "1 tab" : "\(window.tabURLs.count) tabs"
        let summary = ([count] + hosts.prefix(3)).joined(separator: " · ")
        return window.isPrivate ? "Incognito · " + summary : summary
    }
}

@MainActor
final class PickerModel: ObservableObject {
    let url: URL
    let note: String?
    let choices: [PickerChoice]
    @Published var selection = 0
    /// Links clicked while this picker was already open.
    @Published var waiting = 0

    init(url: URL, note: String?, choices: [PickerChoice]) {
        self.url = url
        self.note = note
        self.choices = choices
    }
}

/// Lets a click choose a window even after focus has moved to another app.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Takes keyboard input without activating Link Router, so the app you were in stays in front.
/// Stays open until the user chooses or cancels, even if focus moves elsewhere.
final class PickerPanel: NSPanel {
    let model: PickerModel
    private var finish: ((PickerChoice?, Bool) -> Void)?

    /// `completion` gets the choice (nil if cancelled) and whether to remember it.
    init(model: PickerModel, completion: @escaping (PickerChoice?, Bool) -> Void) {
        self.model = model
        self.finish = completion
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .fullSizeContentView, .titled],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        level = .floating
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = FirstClickHostingView(rootView: PickerView(model: model, choose: { [weak self] index in
            self?.choose(index, remember: NSEvent.modifierFlags.contains(.command))
        }, cancel: { [weak self] in
            self?.complete(nil, remember: false)
        }))
        contentView = host
        setContentSize(host.fittingSize)
    }

    override var canBecomeKey: Bool { true }

    func showAtCursor() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        var origin = NSPoint(x: mouse.x - 24, y: mouse.y - frame.height + 24)
        if let area = screen?.visibleFrame {
            origin.x = max(area.minX + 8, min(origin.x, area.maxX - frame.width - 8))
            origin.y = max(area.minY + 8, min(origin.y, area.maxY - frame.height - 8))
        }
        setFrameOrigin(origin)
        makeKeyAndOrderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey(event) { return }
        super.sendEvent(event)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let remember = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: // Escape
            complete(nil, remember: false)
        case 36, 76: // Return, Enter
            choose(model.selection, remember: remember)
        case 125: // Down
            model.selection = min(model.selection + 1, model.choices.count - 1)
        case 126: // Up
            model.selection = max(model.selection - 1, 0)
        default:
            guard let digit = event.charactersIgnoringModifiers.flatMap({ Int($0) }),
                  (1...9).contains(digit), digit <= model.choices.count else { return false }
            choose(digit - 1, remember: remember)
        }
        return true
    }

    private func choose(_ index: Int, remember: Bool) {
        guard model.choices.indices.contains(index) else { return }
        complete(model.choices[index], remember: remember)
    }

    private func complete(_ choice: PickerChoice?, remember: Bool) {
        // Only the first outcome counts.
        guard let finish else { return }
        self.finish = nil
        orderOut(nil)
        finish(choice, remember)
    }
}

private struct PickerView: View {
    @ObservedObject var model: PickerModel
    let choose: (Int) -> Void
    let cancel: () -> Void

    private let rowHeight: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(model.url.host ?? model.url.lastPathComponent).font(.headline)
                    Spacer()
                    Button(action: cancel) { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Cancel (Esc)").accessibilityLabel("Cancel")
                }
                Text(model.url.absoluteString)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if let note = model.note {
                    Text(note).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.choices.indices, id: \.self) { index in
                            row(index).id(index)
                        }
                    }
                }
                .frame(height: rowHeight * CGFloat(min(model.choices.count, 9)))
                .onChange(of: model.selection) { proxy.scrollTo($0) }
            }

            Text(model.waiting == 0
                 ? "Hold ⌘ while choosing to always do this for the site"
                 : "\(model.waiting) more \(model.waiting == 1 ? "link" : "links") waiting after this one")
                .font(.caption2).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
        }
        .padding(10)
        .frame(width: 400)
        .ignoresSafeArea()
    }

    private func row(_ index: Int) -> some View {
        let choice = model.choices[index]
        let selected = index == model.selection
        return Button { choose(index) } label: {
            HStack(spacing: 10) {
                if let path = BrowserBridge.appURL(choice.browser)?.path {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                        .resizable().frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.title).lineLimit(1)
                    if let detail = choice.detail {
                        Text(detail).font(.caption).lineLimit(1)
                            .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                    }
                }
                Spacer(minLength: 0)
                if index < 9 {
                    Text("\(index + 1)").font(.caption.monospacedDigit())
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: rowHeight)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { model.selection = index } }
    }
}
