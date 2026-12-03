import Foundation
import SogliaKit

/// Settings, history, health snapshots and events, kept as small JSON files
/// in /Library/Application Support/Soglia. History is one JSON line per
/// minute so that recording a sample is an append, not a rewrite.
struct Store: Sendable {
    let directory: URL

    init(directory: URL = URL(fileURLWithPath: "/Library/Application Support/Soglia")) {
        self.directory = directory
    }

    private var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    private var historyURL: URL { directory.appendingPathComponent("history.jsonl") }
    private var healthURL: URL { directory.appendingPathComponent("health.json") }
    private var eventsURL: URL { directory.appendingPathComponent("events.json") }
    private var topUpURL: URL { directory.appendingPathComponent("topup.json") }

    /// Written by the installer next to the daemon.
    var version: String {
        let text = try? String(contentsOf: directory.appendingPathComponent("VERSION"), encoding: .utf8)
        return text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "dev"
    }

    func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func loadSettings() -> ChargeSettings? {
        load(ChargeSettings.self, from: settingsURL)
    }

    func save(_ settings: ChargeSettings) throws {
        try write(settings, to: settingsURL)
    }

    func loadHealth() -> [HealthSnapshot] {
        load([HealthSnapshot].self, from: healthURL) ?? []
    }

    func save(health: [HealthSnapshot]) throws {
        try write(health, to: healthURL)
    }

    func loadEvents() -> [ControllerEvent] {
        load([ControllerEvent].self, from: eventsURL) ?? []
    }

    func save(events: [ControllerEvent]) throws {
        try write(events, to: eventsURL)
    }

    /// When the running top up to 100% started, so it survives a restart.
    func loadTopUpStart() -> Date? {
        load(TopUp.self, from: topUpURL)?.startedAt
    }

    func save(topUpStart start: Date?) throws {
        guard let start else {
            if FileManager.default.fileExists(atPath: topUpURL.path) {
                try FileManager.default.removeItem(at: topUpURL)
            }
            return
        }
        try write(TopUp(startedAt: start), to: topUpURL)
    }

    func loadHistory(since start: Date) -> [HistorySample] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        return data.split(separator: 0x0A).compactMap { line in
            guard let sample = try? SogliaProtocol.decoder.decode(HistorySample.self, from: Data(line)),
                  sample.time >= start else { return nil }
            return sample
        }
    }

    func append(_ sample: HistorySample) throws {
        var line = try SogliaProtocol.encoder.encode(sample)
        line.append(0x0A)
        guard let handle = try? FileHandle(forWritingTo: historyURL) else {
            try line.write(to: historyURL, options: .atomic)
            return
        }
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    /// Rewrites the history with only the samples still kept.
    func replaceHistory(with samples: [HistorySample]) throws {
        var data = Data()
        for sample in samples {
            data.append(try SogliaProtocol.encoder.encode(sample))
            data.append(0x0A)
        }
        try data.write(to: historyURL, options: .atomic)
    }

    private func load<Value: Decodable>(_ type: Value.Type, from url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? SogliaProtocol.decoder.decode(type, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        try SogliaProtocol.encoder.encode(value).write(to: url, options: .atomic)
    }
}

private struct TopUp: Codable {
    var startedAt: Date
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
