import Foundation

final class ConfigStore {
    let configFileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("SSHFSDeck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.configFileURL = dir.appendingPathComponent("config.json")
    }

    func load() -> PersistedState {
        guard FileManager.default.fileExists(atPath: configFileURL.path) else {
            return PersistedState()
        }
        do {
            let data = try Data(contentsOf: configFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(PersistedState.self, from: data)
        } catch {
            return PersistedState()
        }
    }

    func save(_ state: PersistedState) {
        do {
            let dir = configFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: configFileURL, options: .atomic)
        } catch {
            // Silently ignore write failures in UI persistence layer; surfaced in logs if needed.
        }
    }
}
