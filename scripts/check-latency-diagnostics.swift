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
        precondition(header.contains("trigger=slow_key") && header.contains("format=3"))
        precondition(header.contains("trigger_sequence=3") && header.contains("rows=3"))
        precondition(header.contains("window_keys=3") && header.contains("window_slow_keys=1"))
        precondition(header.contains("window_peak_stage=panel"))
        precondition(header.contains("session_keys=5") && header.contains("session_slow_keys=1"))
        precondition(lines.dropFirst(2).map { $0.split(separator: ",")[0] } == ["2", "3", "4"])
        let columns = lines[1].split(separator: ",")
        let values = lines[3].split(separator: ",")
        precondition(values[columns.firstIndex(of: "panel_layout_cpu_ns")!] == "800000")
        precondition(values[columns.firstIndex(of: "panel_opened")!] == "1")
        // Format 3 appends the compose probes last. A hand-made sample never ran the probe:
        // its counts are zero and its class is the pending "-".
        for name in ["compose_proc_cpu_ns", "compose_pageins", "compose_disk_read_bytes",
                     "compose_main_runnable_samples", "compose_main_waiting_samples",
                     "compose_samples", "compose_class"] {
            precondition(columns.contains(Substring(name)), "missing column \(name)")
        }
        precondition(columns.count == values.count)
        precondition(values[columns.lastIndex(of: "compose_samples")!] == "0")
        precondition(values[columns.lastIndex(of: "compose_class")!] == "-")
        checkFormat2Compatibility(columns: columns)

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
        try checkBusyClass(in: directory.appendingPathComponent("busy"), defaults: defaults, post: post)
        checkClassifier()
        try checkCsvReader(auto: auto, in: directory.appendingPathComponent("reader"))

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
        print("Latency diagnostics checks passed: timing columns, immediate stall capture, trigger and post-window, cooldown counts, manual status, failure, retention, truncation, wait-versus-compute classification, and format 2 and 3 reading.")
    }

    private static func checkStallCapture(in directory: URL, defaults: UserDefaults, post: UInt64) throws {
        let diagnostics = LatencyDiagnostics(directory: directory, defaults: defaults, postWindow: post)
        let now = DispatchTime.now().uptimeNanoseconds
        // Exactly 500 ms still uses the ordinary delayed capture.
        diagnostics.record(.init(start: now - 500_000_000, wall: 500_000_000, cpu: 1), now: now)
        precondition(diagnostics.save(at: now) == .busy)

        // Sleeping past the stall threshold: wall time far above CPU time and no paging
        // counters — the snapshot must not claim it was computing.
        let trace = diagnostics.begin()!
        trace.beginCompose()
        Thread.sleep(forTimeInterval: 0.52)
        trace.endCompose()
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
        let sampled = UInt64(row[columns.firstIndex(of: "compose_samples")!])!
        let waitingSamples = UInt64(row[columns.firstIndex(of: "compose_main_waiting_samples")!])!
        precondition(sampled > 10 && waitingSamples * 2 >= sampled, "a sleeping stage must sample as waiting")
        precondition(UInt64(row[columns.firstIndex(of: "compose_proc_cpu_ns")!])! < 50_000_000,
                     "sleeping must not burn a stage's worth of process CPU")
        precondition(row[columns.firstIndex(of: "compose_class")!] == "unknown",
                     "sleeping without paging counters is neither computing, paging nor waiting for a CPU")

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

    /// The 25 format 2 column names and their order must not change: format 3 only appends.
    /// These are the format 2 names, frozen here so a rename in the writer fails this check.
    private static func checkFormat2Compatibility(columns: [Substring]) {
        let expected = """
        sequence,age_ns,wall_ns,cpu_ns,compose_ns,commit_ns,marked_text_ns,cursor_ns,panel_ns,\
        compose_cpu_ns,commit_cpu_ns,marked_text_cpu_ns,cursor_cpu_ns,panel_cpu_ns,\
        panel_layout_ns,panel_layout_cpu_ns,panel_position_ns,panel_position_cpu_ns,\
        panel_scroll_ns,panel_scroll_cpu_ns,panel_visibility_ns,panel_visibility_cpu_ns,\
        panel_opened,panel_expanded,panel_moved
        """.split(separator: ",")
        precondition(Array(columns.prefix(expected.count)) == expected)
        precondition(columns.count == expected.count + 7)
    }

    /// A stall that really computes: wall time, main and process CPU and samples all agree the
    /// stage was on a CPU, and the written row says "cpu".
    private static func checkBusyClass(in directory: URL, defaults: UserDefaults, post: UInt64) throws {
        let diagnostics = LatencyDiagnostics(directory: directory, defaults: defaults, postWindow: post)
        let trace = diagnostics.begin()!
        trace.beginCompose()
        let deadline = Date().addingTimeInterval(0.52)
        var sink = 0
        while Date() < deadline { sink += 1 }
        trace.endCompose()
        precondition(sink > 0)
        precondition(trace.sample.composeClass == .cpu,
                     "a busy stage must be classified as computing")
        diagnostics.record(trace.finish())
        wait { (try? snapshots(in: directory).count) == 1 }
        let csv = try String(contentsOf: snapshots(in: directory)[0], encoding: .utf8)
        let lines = csv.split(separator: "\n")
        let columns = lines[1].split(separator: ",")
        let row = lines[2].split(separator: ",")
        precondition(row[columns.firstIndex(of: "compose_class")!] == "cpu")
        precondition(UInt64(row[columns.firstIndex(of: "compose_proc_cpu_ns")!])! > 400_000_000,
                     "a busy stage's process CPU must follow its wall time")
        precondition(UInt64(row[columns.firstIndex(of: "compose_main_runnable_samples")!])! > 10)
    }

    /// The classification rules themselves, with measured-looking numbers (600 ms wall, 10 ms samples).
    private static func checkClassifier() {
        let w: UInt64 = 600_000_000
        // Main CPU time nearly equals wall time: computing.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 599_000_000, processCpuNs: 600_000_000,
            pageins: 0, diskReadBytes: 0, runnableSamples: 60, waitingSamples: 0, totalSamples: 60) == .cpu)
        // Runnable in every sample yet almost no CPU time: waiting for a CPU.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 2_000_000, processCpuNs: 2_000_000,
            pageins: 0, diskReadBytes: 0, runnableSamples: 58, waitingSamples: 2, totalSamples: 60) == .cpuWait)
        // Asleep with page-ins and disk reads: possible paging.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 1_000_000, processCpuNs: 1_000_000,
            pageins: 4_200, diskReadBytes: 40 << 20, runnableSamples: 2, waitingSamples: 58,
            totalSamples: 60) == .paging)
        // Asleep with no paging counters: waiting on something else, unknown.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 1_000_000, processCpuNs: 1_000_000,
            pageins: 255, diskReadBytes: (1 << 20) - 1, runnableSamples: 0, waitingSamples: 60,
            totalSamples: 60) == .unknown)
        // CPU time says busy while the thread states say asleep: call it out, do not guess.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 590_000_000, processCpuNs: 590_000_000,
            pageins: 0, diskReadBytes: 0, runnableSamples: 10, waitingSamples: 50, totalSamples: 60) == .contradiction)
        // Nothing sampled: insufficient.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 0, processCpuNs: 0, pageins: 0,
            diskReadBytes: 0, runnableSamples: 0, waitingSamples: 0, totalSamples: 0) == .insufficient)
        // Other threads alone can carry the 70%: the stage's wait was still compute pressure.
        precondition(latencyClassifyStage(wallNs: w, mainCpuNs: 5_000_000, processCpuNs: 560_000_000,
            pageins: 0, diskReadBytes: 0, runnableSamples: 20, waitingSamples: 40, totalSamples: 60) == .cpu)
    }

    /// The format-agnostic reader parses snapshots of both formats. Build it first:
    /// swiftc -O scripts/latency-csv.swift -o build/latency-csv, then run this check with
    /// TATAKIKUN_LATENCY_CSV=build/latency-csv.
    private static func checkCsvReader(auto: String, in directory: URL) throws {
        guard let reader = ProcessInfo.processInfo.environment["TATAKIKUN_LATENCY_CSV"] else {
            print("Latency CSV reader check skipped: build scripts/latency-csv.swift and set TATAKIKUN_LATENCY_CSV.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lines = auto.split(separator: "\n")
        let columns = lines[1].split(separator: ",")
        // A format 2 file as the old app wrote it: the same rows without the appended columns.
        var format2 = lines[0].replacingOccurrences(of: "format=3", with: "format=2") + "\n"
        format2 += columns.prefix(25).joined(separator: ",") + "\n"
        for line in lines.dropFirst(2) {
            format2 += line.split(separator: ",").prefix(25).joined(separator: ",") + "\n"
        }
        for (name, contents, format, count) in [("format2.csv", format2, "format=2", 25),
                                                ("format3.csv", auto, "format=3", 32)] {
            let url = directory.appendingPathComponent(name)
            try contents.write(to: url, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: reader)
            process.arguments = [url.path]
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            process.waitUntilExit()
            let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
            precondition(process.terminationStatus == 0, "reader failed on \(name): \(text)")
            precondition(text.contains("\(format) columns=\(count)"), "reader said: \(text)")
        }
    }
}
#endif
