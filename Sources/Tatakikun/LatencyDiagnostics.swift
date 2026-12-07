#if TATAKIKUN_DIAGNOSTICS
import Foundation
import os

/// The input method records numeric timings on its main thread. The writer receives a frozen copy.
final class LatencyDiagnostics {
    static let shared = LatencyDiagnostics(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tatakikun/Latency Diagnostics", isDirectory: true)
    )
    static let preference = "TatakikunLatencyDiagnosticsEnabled"
    static let window: UInt64 = 30_000_000_000
    static let slowKey: UInt64 = 50_000_000
    static let stalledKey: UInt64 = 500_000_000
    static let slots = 4096
    static let maximumBytes = 256 * 1024
    static let retained = 5

    struct Timing {
        var wall: UInt64 = 0
        var cpu: UInt64 = 0

        static func now() -> Timing {
            Timing(wall: DispatchTime.now().uptimeNanoseconds,
                   cpu: clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))
        }
    }

    struct Sample {
        var sequence: UInt64 = 0
        var start: UInt64
        var finished: UInt64 = 0
        var wall: UInt64
        var cpu: UInt64
        var compose = Timing()
        var commit = Timing()
        var markedText = Timing()
        var cursor = Timing()
        var panel = Timing()
        var panelLayout = Timing()
        var panelPosition = Timing()
        var panelScroll = Timing()
        var panelVisibility = Timing()
        var panelOpened = false
        var panelExpanded = false
        var panelMoved = false
        // Format 3: what the process and the main thread's scheduler did across the compose call.
        var composeProcessCPU: UInt64 = 0
        var composePageins: UInt64 = 0
        var composeDiskReadBytes: UInt64 = 0
        var composeRunnableSamples = 0
        var composeWaitingSamples = 0
        var composeSamples = 0
        var composeClass: LatencyStageClass = .pending
    }

    final class Trace {
        private let start = Timing.now()
        private let sampler: LatencyMainThreadSampler
        private var composeStart: Timing?
        private var composeCounters = LatencyProcessCounters()
        lazy var sample = Sample(start: start.wall, wall: 0, cpu: 0)

        init(sampler: LatencyMainThreadSampler) { self.sampler = sampler }

        /// The compose call is starting: take process counters and sample the main thread's
        /// scheduler state until `endCompose`. Called on the main thread, one stage at a time.
        func beginCompose() {
            composeStart = Timing.now()
            composeCounters = LatencyProcessCounters.now()
            sampler.start(mainThread: pthread_mach_thread_np(pthread_self()))
        }

        /// The compose call returned: close the sampling, record the differences and the verdict.
        func endCompose() {
            guard let begin = composeStart else { return }
            composeStart = nil
            let end = Timing.now()
            sample.compose.wall += end.wall - begin.wall
            sample.compose.cpu += end.cpu - begin.cpu
            let counters = LatencyProcessCounters.now()
            sample.composeProcessCPU = counters.cpuNs - composeCounters.cpuNs
            sample.composePageins = counters.pageins - composeCounters.pageins
            sample.composeDiskReadBytes = counters.diskReadBytes - composeCounters.diskReadBytes
            let sampled = sampler.stop()
            sample.composeRunnableSamples = sampled.runnable
            sample.composeWaitingSamples = sampled.waiting
            sample.composeSamples = sampled.samples
            sample.composeClass = latencyClassifyStage(
                wallNs: end.wall - begin.wall, mainCpuNs: end.cpu - begin.cpu,
                processCpuNs: sample.composeProcessCPU, pageins: sample.composePageins,
                diskReadBytes: sample.composeDiskReadBytes, runnableSamples: sampled.runnable,
                waitingSamples: sampled.waiting, totalSamples: sampled.samples)
        }

        func measure(_ stage: WritableKeyPath<Sample, Timing>, since start: Timing?) {
            guard let start else { return }
            let end = Timing.now()
            sample[keyPath: stage].wall += end.wall - start.wall
            sample[keyPath: stage].cpu += end.cpu - start.cpu
        }

        func finish() -> Sample {
            let end = Timing.now()
            sample.wall = end.wall - start.wall
            sample.cpu = end.cpu - start.cpu
            return sample
        }
    }

    struct Totals {
        var keys: UInt64 = 0
        var slowKeys: UInt64 = 0
        var peak: Sample?
    }

    struct Snapshot {
        let samples: [Sample]
        let end: UInt64
        let anchor: UInt64
        let captured: Date
        let trigger: Sample?
        let ringTruncated: Bool
        let totals: Totals
    }

    enum SaveRequest: Equatable { case accepted, noData, busy, disabled }

    private let directory: URL
    private let writer = DispatchQueue(label: "com.tatakikun.latency-diagnostics", qos: .utility)
    private let defaults: UserDefaults
    private let postWindow: UInt64
    private var ring = [Sample?](repeating: nil, count: slots)
    private var next = 0
    private var sequence: UInt64 = 0
    private var totals = Totals()
    private var session = UUID()
    private var latestDropped: UInt64?
    private var lastAutomatic: UInt64?
    private var lastStall: UInt64?
    private var pendingTrigger: Sample?
    private let logger = Logger(subsystem: "com.tatakikun.inputmethod.Tatakikun", category: "LatencyDiagnostics")
    private var pendingWrites = 0
    private let composeSampler = LatencyMainThreadSampler()

    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.preference)
            if !enabled {
                ring = [Sample?](repeating: nil, count: Self.slots)
                next = 0
                totals = Totals()
                session = UUID()
                latestDropped = nil
                lastAutomatic = nil
                lastStall = nil
                pendingTrigger = nil
            }
        }
    }

    init(directory: URL, defaults: UserDefaults = .standard, postWindow: UInt64 = 2_000_000_000) {
        self.directory = directory
        self.defaults = defaults
        self.postWindow = postWindow
        enabled = defaults.bool(forKey: Self.preference)
    }

    func begin() -> Trace? { enabled ? Trace(sampler: composeSampler) : nil }

    func record(_ sample: Sample, now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        guard enabled else { return }
        var sample = sample
        sequence += 1
        sample.sequence = sequence
        sample.finished = now
        totals.keys += 1
        if sample.wall > Self.slowKey { totals.slowKeys += 1 }
        if sample.wall > (totals.peak?.wall ?? 0) { totals.peak = sample }
        if let evicted = ring[next] { latestDropped = evicted.finished }
        ring[next] = sample
        next = (next + 1) % Self.slots
        // A stall takes priority over the ordinary cooldown and any capture already in flight.
        if sample.wall > Self.stalledKey, Self.cooldownElapsed(since: lastStall, now: now) {
            lastStall = now
            lastAutomatic = now
            pendingTrigger = nil
            let snapshot = capture(at: Date(), anchor: now, end: now, trigger: sample)
            enqueue(snapshot, session: session)
            return
        }
        guard sample.wall > Self.slowKey, pendingTrigger == nil, pendingWrites == 0,
              Self.cooldownElapsed(since: lastAutomatic, now: now) else { return }
        let captured = Date()
        lastAutomatic = now
        pendingTrigger = sample
        DispatchQueue.main.asyncAfter(deadline: .now() + .nanoseconds(Int(postWindow))) { [self] in
            guard pendingTrigger?.sequence == sample.sequence else { return }
            pendingTrigger = nil
            let snapshot = capture(at: captured, anchor: now, end: now + postWindow, trigger: sample)
            enqueue(snapshot, session: session)
        }
    }

    @discardableResult
    func save(at now: UInt64 = DispatchTime.now().uptimeNanoseconds,
              completion: ((Result<URL, Error>) -> Void)? = nil) -> SaveRequest {
        guard enabled else { return .disabled }
        guard pendingWrites == 0, pendingTrigger == nil else { return .busy }
        let snapshot = capture(at: Date(), anchor: now, end: now, trigger: nil)
        guard !snapshot.samples.isEmpty else { return .noData }
        enqueue(snapshot, session: session, completion: completion)
        return .accepted
    }

    private static func cooldownElapsed(since last: UInt64?, now: UInt64) -> Bool {
        guard let last else { return true }
        return now >= last && now - last >= window
    }

    private func capture(at captured: Date, anchor: UInt64, end: UInt64, trigger: Sample?) -> Snapshot {
        let start = anchor >= Self.window ? anchor - Self.window : 0
        var samples = (ring[next...] + ring[..<next]).compactMap { $0 }.filter {
            $0.finished >= start && $0.finished <= end
        }
        if let trigger, !samples.contains(where: { $0.sequence == trigger.sequence }) {
            samples.insert(trigger, at: 0)
        }
        return Snapshot(samples: samples, end: end, anchor: anchor, captured: captured, trigger: trigger,
                        ringTruncated: latestDropped.map { $0 >= start } ?? false, totals: totals)
    }

    private func enqueue(_ snapshot: Snapshot, session: UUID, completion: ((Result<URL, Error>) -> Void)? = nil) {
        pendingWrites += 1
        writer.async { [self] in
            let result = Result { try Self.write(snapshot, session: session, to: directory) }
            if case let .failure(error) = result {
                logger.error("Could not save latency snapshot (code \((error as NSError).code)).")
            }
            DispatchQueue.main.async { [self] in
                pendingWrites -= 1
                completion?(result)
            }
        }
    }

    @discardableResult
    static func write(_ snapshot: Snapshot, session: UUID, to directory: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let millis = Int64(snapshot.captured.timeIntervalSince1970 * 1000)
        let endMillis = millis + Int64((snapshot.end - snapshot.anchor) / 1_000_000)
        let baseColumns = "sequence,age_ns,wall_ns,cpu_ns,compose_ns,commit_ns,marked_text_ns,cursor_ns,panel_ns"
        let extraColumns = "compose_cpu_ns,commit_cpu_ns,marked_text_cpu_ns,cursor_cpu_ns,panel_cpu_ns,panel_layout_ns,panel_layout_cpu_ns,panel_position_ns,panel_position_cpu_ns,panel_scroll_ns,panel_scroll_cpu_ns,panel_visibility_ns,panel_visibility_cpu_ns,panel_opened,panel_expanded,panel_moved"
        // Format 3 appends the compose-stage probes last, so format 2 readers stay valid.
        let probeColumns = "compose_proc_cpu_ns,compose_pageins,compose_disk_read_bytes,compose_main_runnable_samples,compose_main_waiting_samples,compose_samples,compose_class"

        func row(_ s: Sample) -> String {
            let values: [UInt64] = [
                s.sequence, snapshot.end - min(snapshot.end, s.start), s.wall, s.cpu,
                s.compose.wall, s.commit.wall, s.markedText.wall, s.cursor.wall, s.panel.wall,
                s.compose.cpu, s.commit.cpu, s.markedText.cpu, s.cursor.cpu, s.panel.cpu,
                s.panelLayout.wall, s.panelLayout.cpu, s.panelPosition.wall, s.panelPosition.cpu,
                s.panelScroll.wall, s.panelScroll.cpu, s.panelVisibility.wall, s.panelVisibility.cpu,
                s.panelOpened ? 1 : 0, s.panelExpanded ? 1 : 0, s.panelMoved ? 1 : 0,
                s.composeProcessCPU, s.composePageins, s.composeDiskReadBytes,
                UInt64(s.composeRunnableSamples), UInt64(s.composeWaitingSamples), UInt64(s.composeSamples),
            ]
            return values.map { String($0) }.joined(separator: ",") + ",\(s.composeClass.rawValue)\n"
        }

        let triggerSequence = snapshot.trigger?.sequence
        var rows: [(sample: Sample, text: String)] = []
        // Keep the trigger even if dense activity exceeds the export budget. Leave space for metadata.
        var byteCount = 2048
        if let trigger = snapshot.trigger {
            let text = row(trigger)
            rows.append((trigger, text))
            byteCount += text.utf8.count
        }
        for sample in snapshot.samples.reversed() where sample.sequence != triggerSequence {
            let text = row(sample)
            guard byteCount + text.utf8.count <= maximumBytes else { break }
            byteCount += text.utf8.count
            rows.append((sample, text))
        }
        rows.sort { $0.sample.sequence < $1.sample.sequence }
        let first = rows.map(\.sample.start).min() ?? snapshot.end
        let last = rows.map(\.sample.finished).max() ?? first
        let peak = snapshot.samples.max { $0.wall < $1.wall }
        func peakStage(_ sample: Sample?) -> String {
            guard let sample else { return "-" }
            return [("compose", sample.compose.wall), ("commit", sample.commit.wall),
                    ("marked_text", sample.markedText.wall), ("cursor", sample.cursor.wall), ("panel", sample.panel.wall)]
                .max { $0.1 < $1.1 }.flatMap { $0.1 > 0 ? $0.0 : nil } ?? "-"
        }
        let slow = snapshot.samples.filter { $0.wall > slowKey }.count
        let trigger = triggerSequence.map(String.init) ?? "-"
        let header = [
            "# captured_unix_ms=\(millis) trigger=\(snapshot.trigger == nil ? "manual" : "slow_key") format=3 session=\(session)",
            "trigger_sequence=\(trigger) window_end_unix_ms=\(endMillis) coverage_ns=\(last - min(first, last)) rows=\(rows.count) window_keys=\(snapshot.samples.count) window_slow_keys=\(slow)",
            "ring_truncated=\(snapshot.ringTruncated ? 1 : 0) file_truncated=\(rows.count < snapshot.samples.count ? 1 : 0)",
            "window_peak_sequence=\(peak?.sequence ?? 0) window_peak_ns=\(peak?.wall ?? 0) window_peak_stage=\(peakStage(peak))",
            "session_keys=\(snapshot.totals.keys) session_slow_keys=\(snapshot.totals.slowKeys) session_peak_sequence=\(snapshot.totals.peak?.sequence ?? 0) session_peak_ns=\(snapshot.totals.peak?.wall ?? 0) session_peak_stage=\(peakStage(snapshot.totals.peak))",
        ].joined(separator: " ")
        var data = Data("\(header)\n\(baseColumns),\(extraColumns),\(probeColumns)\n".utf8)
        for entry in rows { data.append(contentsOf: entry.text.utf8) }
        let url = directory.appendingPathComponent("Latency-\(millis)-\(UUID().uuidString).csv")
        try data.write(to: url, options: .atomic)
        let snapshots = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Latency-") && $0.pathExtension == "csv" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for expired in snapshots.dropFirst(retained) { try files.removeItem(at: expired) }
        return url
    }
}
#endif
