import Foundation
import LinkRouterCore

@MainActor
final class ConfigStore: ObservableObject {
    @Published var config: Config {
        didSet { if config != oldValue { save() } }
    }
    @Published var lastError: String?

    private let fileURL: URL

    init() {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LinkRouter", isDirectory: true)
        fileURL = folder.appendingPathComponent("config.json")
        config = Config()

        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            config = try JSONDecoder().decode(Config.self, from: data)
        } catch {
            // Keep the unreadable file so saving new rules can't destroy it.
            let backup = folder.appendingPathComponent("config-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            lastError = "Your rules file couldn't be read. It was kept as \(backup.lastPathComponent)."
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: fileURL, options: .atomic)
        } catch {
            lastError = "Couldn't save rules: \(error.localizedDescription)"
        }
    }
}
