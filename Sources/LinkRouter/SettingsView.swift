import AppKit
import SwiftUI
import LinkRouterCore

struct SettingsView: View {
    @ObservedObject var store: ConfigStore
    @State private var isDefault = DefaultBrowser.isLinkRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !isDefault {
                HStack {
                    Text("Links won't come through until Link Router is your default browser.")
                    Spacer()
                    Button("Make Default") { makeDefault() }.buttonStyle(.borderedProminent)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
            }
            if let error = store.lastError {
                HStack {
                    Text(error).foregroundStyle(.red)
                    Spacer()
                    Button("Dismiss") { store.lastError = nil }
                }
            }

            Picker("When no rule applies:", selection: $store.config.fallback) {
                Text("Ask me").tag(Fallback.ask)
                Text("Use Chrome's front window").tag(Fallback.chromeFront)
                Text("Use Safari's front window").tag(Fallback.safariFront)
            }
            .fixedSize()

            HStack {
                Text("Rules").font(.headline)
                Text("The first match wins. Drag to reorder.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Add Rule") { store.config.rules.append(Rule()) }
            }

            if store.config.rules.isEmpty {
                Text("No rules yet. Add one here, or hold ⌘ when you pick a window.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach($store.config.rules) { $rule in
                        RuleRow(rule: $rule) { store.config.rules.removeAll { $0.id == rule.id } }
                    }
                    .onMove { store.config.rules.move(fromOffsets: $0, toOffset: $1) }
                }
            }

            Text("Hold ⌥ while clicking a link to choose a window even if a rule applies.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(minWidth: 580, minHeight: 420)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isDefault = DefaultBrowser.isLinkRouter
        }
    }

    private func makeDefault() {
        Task {
            do {
                try await DefaultBrowser.claim()
            } catch {
                store.lastError = "The default browser wasn't changed: \(error.localizedDescription)"
            }
            isDefault = DefaultBrowser.isLinkRouter
        }
    }
}

private struct RuleRow: View {
    @Binding var rule: Rule
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Enabled", isOn: $rule.enabled).labelsHidden()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Links to")
                    TextField("any site, or github.com/acme", text: $rule.urlPattern)
                    Text("from")
                    Picker("Source app", selection: $rule.sourceApp) {
                        Text("any app").tag("")
                        ForEach(sourceApps, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().frame(width: 150)
                }
                HStack {
                    Text("open in")
                    Picker("Browser", selection: $rule.browser) {
                        ForEach(Browser.allCases) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().frame(width: 95)
                    Picker("Window", selection: $rule.match) {
                        Text("window with a tab on").tag(WindowMatch.hasTab)
                        // Only Chrome lets people name windows.
                        if rule.browser == .chrome { Text("window named").tag(WindowMatch.named) }
                        Text("front window").tag(WindowMatch.front)
                        Text("new window").tag(WindowMatch.new)
                    }
                    .labelsHidden().frame(width: 175)
                    if rule.match.needsValue {
                        TextField(rule.match == .named ? "Work" : "linear.app", text: $rule.matchValue)
                    }
                }
                if !rule.isComplete {
                    Text("Not active yet: add a site or app, and say which window.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .textFieldStyle(.roundedBorder)
            Button(role: .destructive, action: delete) { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Delete rule")
        }
        .padding(.vertical, 6)
        .onChange(of: rule.browser) { browser in
            if browser != .chrome, rule.match == .named { rule.match = .hasTab }
        }
    }

    private struct SourceApp { let id: String; let name: String }

    /// Running apps, plus the saved one if it isn't running.
    private var sourceApps: [SourceApp] {
        var names: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier { names[id] = app.localizedName ?? id }
        }
        if !rule.sourceApp.isEmpty, names[rule.sourceApp] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.sourceApp)
            names[rule.sourceApp] = url?.deletingPathExtension().lastPathComponent ?? rule.sourceApp
        }
        return names.map { SourceApp(id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
