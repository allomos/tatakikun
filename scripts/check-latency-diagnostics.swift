#if TATAKIKUN_DIAGNOSTICS
import Foundation

@main
enum CheckLatencyDiagnostics {
    static func main() throws {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = UserDefaults(suiteName: id)!
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: id)
        }
        let post: UInt64 = 5_000_000
        let diagnostics = LatencyDiagnostics(directory: directory, defaults: defaults, postWindow: post)
        precondition(diagnostics.begin() == nil && diagnostics.save() == .disabled)
        diagnostics.enabled = true
        precondition(diagnostics.begin() != nil && diagnostics.save() == .noData)

        let now: UInt64 = 100_000_000_000
        diagnostics.record(.init(start: now - 31_000_000_001, wall: 1, cpu: 1), now: now - 31_000_000_000)
        diagnostics.record(.init(start: now - 20_000_000_002, wall: 2, cpu: 1), now: now - 20_000_000_000)
        var trigger = LatencyDiagnostics.Sample(start: now - 51_000_000, wall: 51_000_000, cpu: 7)
        trigger.panel.wall = 40_000_000
        trigger.panelLayout = .init(wall: 4_000_000, cpu: 800_000)
        trigger.panelOpened = true
        diagnostics.record(trigger, now: now)
        precondition(diagnostics.save(at: now) == .busy)
        diagnostics.record(.init(start: now + 1, wall: 2, cpu: 1), now: now + 3)
        // A callback recorded after the requested end is excluded even if the main timer fires late.
        diagnostics.record(.init(start: now + post + 1, wall: 2, cpu: 1), now: now + post + 3)
        wait { (try? snapshots(in: directory).count) == 1 }

        let auto = try String(contentsOf: snapshots(in: directory)[0], encoding: .utf8)
        let lines = auto.split(separator: "\n")
        let header = lines[0]
        precondition(header.contains("trigger=slow_key") && header.contains("format=2"))
        precondition(header.contains("trigger_sequence=3") && header.contains("rows=3"))
        precondition(header.contains("window_keys=3") && header.contains("window_slow_keys=1"))
        precondition(header.contains("window_peak_stage=panel"))
        precondition(header.contains("session_keys=5") && header.contains("session_slow_keys=1"))
        precondition(lines.dropFirst(2).map { $0.split(separator: ",")[0] } == ["2", "3", "4"])
        let columns = lines[1].split(separator: ",")
        let values = lines[3].split(separator: ",")
        precondition(values[columns.firstIndex(of: "panel_layout_cpu_ns")!] == "800000")
        precondition(values[columns.firstIndex(of: "panel_opened")!] == "1")

        let cooldownKey = now + 1_000_000_000
        diagnostics.record(.init(start: cooldownKey - 70_000_000, wall: 70_000_000, cpu: 9), now: cooldownKey)
        var saved: URL?
        wait {
            if saved != nil { return true }
            if (try? snapshots(in: directory).count) == 1 {
                _ = diagnostics.save(at: cooldownKey) { saved = try? $0.get() }
            }
            return false
        }
        let manual = try String(contentsOf: saved!, encoding: .utf8)
        precondition(manual.contains("trigger=manual") && manual.contains("session_slow_keys=2"))
        precondition(manual.contains("session_peak_ns=70000000") && manual.contains("window_peak_sequence=6"))

        try checkStallCapture(in: directory.appendingPathComponent("stalls"), defaults: defaults, post: post)

        let full = (0..<LatencyDiagnostics.slots).map { index -> LatencyDiagnostics.Sample in
            let timing = LatencyDiagnostics.Timing(wall: UInt64.max, cpu: UInt64.max)
            var sample = LatencyDiagnostics.Sample(sequence: UInt64(index + 1), start: now, finished: now,
                                                   wall: UInt64.max, cpu: UInt64.max)
            sample.compose = timing
            sample.panel = timing
            sample.panelLayout = timing
            return sample
        }
        for i in 0..<6 {
            try LatencyDiagnostics.write(.init(samples: full, end: now, anchor: now,
                captured: Date().addingTimeInterval(Double(i + 1)), trigger: full.first, ringTruncated: true,
                totals: .init(keys: UInt64(full.count), slowKeys: UInt64(full.count), peak: full.first)),
                session: UUID(), to: directory)
        }
        let final = try snapshots(in: directory)
        precondition(final.count == LatencyDiagnostics.retained)
        for url in final {
            let data = try Data(contentsOf: url)
            precondition(data.count <= LatencyDiagnostics.maximumBytes && data.count > 250_000)
            let output = String(decoding: data, as: UTF8.self)
            precondition(output.contains("trigger_sequence=1") && output.contains("\n1,"))
            precondition(output.contains("ring_truncated=1") && output.contains("file_truncated=1"))
        }
        diagnostics.enabled = false
        precondition(diagnostics.save(at: now) == .disabled)

        let badDestination = directory.appendingPathComponent("file-instead-of-folder")
        try Data().write(to: badDestination)
        let broken = LatencyDiagnostics(directory: badDestination, defaults: defaults)
        broken.enabled = true
        broken.record(.init(start: now, wall: 1, cpu: 1), now: now)
        var failed = false
        precondition(broken.save(at: now) { result in
            if case .failure = result { failed = true }
        } == .accepted)
        wait { failed }
        print("Latency diagnostics checks passed: timing columns, immediate stall capture, trigger and post-window, cooldown counts, manual status, failure, retention and truncation.")
    }

    private static func checkStallCapture(in directory: URL, defaults: UserDefaults, post: UInt64) throws {
        let diagnostics = LatencyDiagnostics(directory: directory, defaults: defaults, postWindow: post)
        let now = DispatchTime.now().uptimeNanoseconds
        // Exactly 500 ms still uses the ordinary delayed capture.
        diagnostics.record(.init(start: now - 500_000_000, wall: 500_000_000, cpu: 1), now: now)
        precondition(diagnostics.save(at: now) == .busy)

        let trace = diagnostics.begin()!
        let compose = LatencyDiagnostics.Timing.now()
        Thread.sleep(forTimeInterval: 0.52)
        trace.measure(\.compose, since: compose)
        let panel = LatencyDiagnostics.Timing.now()
        Thread.sleep(forTimeInterval: 0.001)
        trace.measure(\.panel, since: panel)
        let stallTime = DispatchTime.now().uptimeNanoseconds
        diagnostics.record(trace.finish(), now: stallTime)

        // Keep the main run loop stopped. The CSV must appear without a main-queue callback.
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && (try? snapshots(in: directory).count) != 1 {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let first = try snapshots(in: directory)
        precondition(first.count == 1)
        let csv = try String(contentsOf: first[0], encoding: .utf8)
        let lines = csv.split(separator: "\n")
        precondition(lines[0].contains("trigger_sequence=2") && lines[0].contains("rows=2"))
        let columns = lines[1].split(separator: ",")
        let row = lines[3].split(separator: ",")
        precondition(row[0] == "2")
        precondition(UInt64(row[columns.firstIndex(of: "compose_ns")!])! > 500_000_000)
        precondition(UInt64(row[columns.firstIndex(of: "panel_ns")!])! > 0)

        let cooldownKey = stallTime + LatencyDiagnostics.window - 1
        let laterStall: UInt64 = 600_000_000
        diagnostics.record(.init(start: cooldownKey - laterStall, wall: laterStall, cpu: 1), now: cooldownKey)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let duringCooldown = try snapshots(in: directory)
        precondition(duringCooldown == first)

        // A manual write in flight cannot suppress a stall once its cooldown has expired.
        var manualFinished = false
        precondition(diagnostics.save(at: cooldownKey) { manualFinished = (try? $0.get()) != nil } == .accepted)
        let nextStall = cooldownKey + 1
        diagnostics.record(.init(start: nextStall - laterStall, wall: laterStall, cpu: 1), now: nextStall)
        precondition(diagnostics.save(at: nextStall) == .busy)
        wait { manualFinished && (try? snapshots(in: directory).count) == 3 }
        let outputs = try snapshots(in: directory).map { try String(contentsOf: $0, encoding: .utf8) }
        precondition(outputs.contains { $0.contains("trigger_sequence=4") && $0.contains("\n4,") })
        precondition(outputs.contains { $0.contains("trigger=manual") && $0.contains("session_slow_keys=3") })
    }

    private static func wait(_ completed: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if completed() { return }
        }
        preconditionFailure("Timed out waiting for a latency snapshot")
    }

    private static func snapshots(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "csv" }
    }
}
#endif
