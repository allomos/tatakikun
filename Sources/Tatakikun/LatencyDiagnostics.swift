#if TATAKIKUN_DIAGNOSTICS
import Foundation
import os

/// Used on the input method's main thread. The writer only receives immutable numeric samples.
final class LatencyDiagnostics {
    static let shared = LatencyDiagnostics(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tatakikun/Latency Diagnostics", isDirectory: true)
    )
    static let preference = "TatakikunLatencyDiagnosticsEnabled"
    static let window: UInt64 = 30_000_000_000
    static let slowKey: UInt64 = 50_000_000
    static let slots = 4096
    static let maximumBytes = 256 * 1024
    static let retained = 5

    struct Sample {
        var sequence: UInt64 = 0
        var start: UInt64
        var wall: UInt64
        var cpu: UInt64
        var compose: UInt64 = 0
        var commit: UInt64 = 0
        var markedText: UInt64 = 0
        var cursor: UInt64 = 0
        var panel: UInt64 = 0
    }

    final class Trace {
        var sample = Sample(start: DispatchTime.now().uptimeNanoseconds, wall: 0, cpu: 0)
        private let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)

        func measure(_ stage: WritableKeyPath<Sample, UInt64>, since start: UInt64) {
            sample[keyPath: stage] += DispatchTime.now().uptimeNanoseconds - start
        }

        func finish() -> Sample {
            sample.wall = DispatchTime.now().uptimeNanoseconds - sample.start
            sample.cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart
            return sample
        }
    }

    private let directory: URL
    private let writer: DispatchQueue
    private let defaults: UserDefaults
    private var ring = [Sample?](repeating: nil, count: slots)
    private var next = 0
    private var sequence: UInt64 = 0
    private var lastAutomatic: UInt64?
    private let logger = Logger(subsystem: "com.tatakikun.inputmethod.Tatakikun", category: "LatencyDiagnostics")
    private var writePending = false

    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.preference)
            if !enabled {
                ring = [Sample?](repeating: nil, count: Self.slots)
                next = 0
                lastAutomatic = nil
            }
        }
    }

    init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
        writer = DispatchQueue(label: "com.tatakikun.latency-diagnostics", qos: .utility)
        enabled = defaults.bool(forKey: Self.preference)
    }

    func begin() -> Trace? { enabled ? Trace() : nil }

    func record(_ sample: Sample, now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        guard enabled else { return }
        var sample = sample
        sequence += 1
        sample.sequence = sequence
        ring[next] = sample
        next = (next + 1) % Self.slots
        if sample.wall > Self.slowKey, lastAutomatic.map({ now - $0 >= Self.window }) ?? true,
           save(at: now, trigger: "slow_key") {
            lastAutomatic = now
        }
    }

    @discardableResult
    func save(at now: UInt64 = DispatchTime.now().uptimeNanoseconds, trigger: String = "manual") -> Bool {
        guard enabled, !writePending else { return false }
        let samples = (ring[next...] + ring[..<next]).compactMap { $0 }.filter {
            now >= $0.start && now - $0.start <= Self.window
        }
        guard !samples.isEmpty else { return false }
        writePending = true
        let captured = Date()
        writer.async { [self] in
            defer { DispatchQueue.main.async { self.writePending = false } }
            do {
                try Self.write(samples, at: now, captured: captured, trigger: trigger, to: directory)
            } catch {
                logger.error("Could not save latency snapshot (code \((error as NSError).code)).")
            }
        }
        return true
    }

    static func write(_ samples: [Sample], at now: UInt64, captured: Date, trigger: String, to directory: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let millis = Int64(captured.timeIntervalSince1970 * 1000)
        var data = Data("# captured_unix_ms=\(millis) trigger=\(trigger)\nsequence,age_ns,wall_ns,cpu_ns,compose_ns,commit_ns,marked_text_ns,cursor_ns,panel_ns\n".utf8)
        var rows: [String] = []
        var byteCount = data.count
        for s in samples.reversed() {
            let row = "\(s.sequence),\(now - s.start),\(s.wall),\(s.cpu),\(s.compose),\(s.commit),\(s.markedText),\(s.cursor),\(s.panel)\n"
            guard byteCount + row.utf8.count <= maximumBytes else { break }
            byteCount += row.utf8.count
            rows.append(row)
        }
        for row in rows.reversed() { data.append(contentsOf: row.utf8) }
        let name = "Latency-\(millis)-\(UUID().uuidString).csv"
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        let snapshots = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Latency-") && $0.pathExtension == "csv" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for expired in snapshots.dropFirst(retained) { try files.removeItem(at: expired) }
    }
}
#endif
