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
        let diagnostics = LatencyDiagnostics(directory: directory, defaults: defaults)
        precondition(diagnostics.begin() == nil && !diagnostics.save())
        diagnostics.enabled = true
        precondition(diagnostics.begin() != nil)

        let now: UInt64 = 100_000_000_000
        diagnostics.record(.init(start: now - 31_000_000_000, wall: 1, cpu: 1), now: now)
        diagnostics.record(.init(start: now - 20_000_000_000, wall: 2, cpu: 1), now: now)
        diagnostics.record(.init(start: now - 51_000_000, wall: 51_000_000, cpu: 7), now: now)
        waitForFiles(in: directory, count: 1)
        let auto = try String(contentsOf: snapshots(in: directory)[0], encoding: .utf8)
        precondition(auto.contains("trigger=slow_key") && !auto.contains("31000000000"))
        precondition(auto.contains("2,20000000000,2,1,") && auto.contains("3,51000000,51000000,7,"))

        // Allow the main-queue completion of the automatic write to clear the pending state.
        let until = Date().addingTimeInterval(2)
        var accepted = false
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            accepted = diagnostics.save(at: now + 1_000_000)
        } while !accepted && Date() < until
        precondition(accepted)
        waitForFiles(in: directory, count: 2)
        let recorded = try snapshots(in: directory).map { try String(contentsOf: $0, encoding: .utf8) }
        precondition(recorded.contains { $0.contains("trigger=manual") })

        let sample = LatencyDiagnostics.Sample(sequence: UInt64.max, start: now, wall: UInt64.max,
            cpu: UInt64.max, compose: UInt64.max, commit: UInt64.max, markedText: UInt64.max,
            cursor: UInt64.max, panel: UInt64.max)
        for i in 0..<6 {
            try LatencyDiagnostics.write(Array(repeating: sample, count: LatencyDiagnostics.slots),
                at: now, captured: Date().addingTimeInterval(Double(i + 1)), trigger: "retention-test", to: directory)
        }
        let final = try snapshots(in: directory)
        precondition(final.count == LatencyDiagnostics.retained)
        for url in final {
            let data = try Data(contentsOf: url)
            precondition(data.count <= LatencyDiagnostics.maximumBytes && data.count > 250_000)
            precondition(String(decoding: data, as: UTF8.self).contains("trigger=retention-test"))
        }
        diagnostics.enabled = false
        precondition(!diagnostics.save(at: now))
        print("Latency diagnostics: rolling window, automatic and manual capture, retention, file limit and disable passed.")
    }

    private static func waitForFiles(in directory: URL, count: Int) {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if (try? snapshots(in: directory).count) == count { return }
        }
        preconditionFailure("Timed out waiting for \(count) snapshots")
    }

    private static func snapshots(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "csv" }
    }
}
#endif
