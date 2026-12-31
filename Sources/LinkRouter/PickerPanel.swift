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
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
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
        let size = host.fittingSize
        contentView = Self.surface(around: host)
        setContentSize(size)
    }

    private static let cornerRadius: CGFloat = 24

    /// Liquid Glass where macOS has it, otherwise the standard frosted blur.
    private static func surface(around content: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            // Clear glass lets the desktop show through; the tint keeps text readable over anything.
            glass.style = .clear
            glass.tintColor = NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return NSColor(white: isDark ? 0.12 : 0.96, alpha: 0.65)
            }
            return glass
        }
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active // Stay frosted when another app has focus.
        blur.maskImage = roundedMask(radius: cornerRadius)
        content.frame = blur.bounds
        content.autoresizingMask = [.width, .height]
        blur.addSubview(content)
        return blur
    }

    /// A stretchable mask, which also gives the window shadow its rounded shape.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        return mask
    }

    override var canBecomeKey: Bool { true }

    /// Centers on the screen with the pointer, which is where the link was clicked.
    func showCentered() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2))
        }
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

    private let rowHeight: CGFloat = 52

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header.padding(.horizontal, 10).padding(.top, 4)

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
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
        }
        .padding(12)
        .frame(width: 420)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(model.url.host ?? model.url.lastPathComponent)
                    .font(.title3.weight(.semibold)).lineLimit(1)
                Spacer()
                Button(action: cancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Cancel (Esc)").accessibilityLabel("Cancel")
            }
            Text(model.url.absoluteString)
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            if let note = model.note {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let choice = model.choices[index]
        let selected = index == model.selection
        let quiet = selected ? Color.white.opacity(0.85) : Color.secondary
        return Button { choose(index) } label: {
            HStack(spacing: 12) {
                if let path = BrowserBridge.appURL(choice.browser)?.path {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                        .resizable().frame(width: 30, height: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.title).font(.body.weight(.medium)).lineLimit(1)
                    if let detail = choice.detail {
                        Text(detail).font(.caption).foregroundStyle(quiet).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if index < 9 {
                    Text("\(index + 1)")
                        .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(quiet)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selected ? Color.white.opacity(0.2) : Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: rowHeight)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { model.selection = index } }
    }
}
