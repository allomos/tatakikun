#if TATAKIKUN_DIAGNOSTICS
import Foundation

/// Process-wide counters for this process: CPU across all threads (System time included),
/// page-ins, and bytes read from disk. `proc_pid_rusage` reaches `rusage_info_v2`'s
/// `ri_diskio_bytesread` only through the v3 layout, so the field is read from raw memory.
struct LatencyProcessCounters {
    var cpuNs: UInt64 = 0
    var pageins: UInt64 = 0
    var diskReadBytes: UInt64 = 0

    static func now() -> LatencyProcessCounters {
        var counters = LatencyProcessCounters(cpuNs: clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))
        var usage = rusage_info_v3()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V3, $0)
            }
        }
        guard result == 0 else { return counters }
        counters.pageins = usage.ri_pageins
        counters.diskReadBytes = withUnsafeBytes(of: usage.ri_diskio_bytesread) {
            $0.loadUnaligned(as: UInt64.self)
        }
        return counters
    }
}

/// One readable scheduler state for a thread sampled from another thread.
enum LatencyThreadState: Equatable {
    case running  // running or runnable: on a CPU, or waiting for one
    case waiting  // sleeping on a resource (device, wait queue)
    case stopped  // stopped by a debugger, or halted
    case invalid  // the thread could not be sampled
}

/// The Mach state of `thread`, seen from another thread. The main thread's port comes from
/// `pthread_mach_thread_np(pthread_self())`. Mach's RUNNING covers executing and runnable alike.
func latencyThreadState(_ thread: thread_t) -> LatencyThreadState {
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size
        / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return .invalid }
    switch info.run_state {
    case TH_STATE_RUNNING: return .running
    case TH_STATE_WAITING, TH_STATE_UNINTERRUPTIBLE: return .waiting
    case TH_STATE_STOPPED, TH_STATE_HALTED: return .stopped
    default: return .invalid
    }
}

/// Samples the main thread's scheduler state while compose runs, so a slow key can tell
/// waiting for a CPU apart from sleeping and from computing. `start` and `stop` run on the
/// main thread, one compose stage at a time; only the timer handler runs elsewhere.
final class LatencyMainThreadSampler {
    static let interval: UInt64 = 10_000_000
    static let maximumSamples = 4096

    private let queue = DispatchQueue(label: "com.tatakikun.latency-compose-sampler", qos: .utility)
    private let gate = NSLock()
    private var source: DispatchSourceTimer?
    private var collecting = false
    private var runnable = 0
    private var waiting = 0
    private var samples = 0

    /// Watch `mainThread` every `interval` nanoseconds until `stop` is called.
    func start(mainThread: thread_t, interval: UInt64 = LatencyMainThreadSampler.interval) {
        gate.lock()
        runnable = 0; waiting = 0; samples = 0; collecting = true
        gate.unlock()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .nanoseconds(Int(interval)),
                       repeating: .nanoseconds(Int(interval)), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.sample(mainThread) }
        source = timer
        timer.resume()
    }

    /// Stop and return what was sampled. A handler already in flight adds nothing after this.
    func stop() -> (runnable: Int, waiting: Int, samples: Int) {
        gate.lock()
        collecting = false
        let source = self.source
        self.source = nil
        let counts = (runnable, waiting, samples)
        gate.unlock()
        source?.cancel()
        return counts
    }

    private func sample(_ thread: thread_t) {
        let state = latencyThreadState(thread)
        gate.lock()
        defer { gate.unlock() }
        guard collecting, samples < Self.maximumSamples else { return }
        samples += 1
        switch state {
        case .running: runnable += 1
        case .waiting: waiting += 1
        case .stopped, .invalid: break  // in the total: evidence that neither wait nor run was seen
        }
    }
}

/// What a stage's wait was: computing, waiting for a CPU, paged out, or unclear.
enum LatencyStageClass: String {
    case pending = "-"
    case insufficient = "insufficient"
    case cpu = "cpu"
    case cpuWait = "cpu_wait"
    case paging = "paging"
    case contradiction = "contradiction"
    case unknown = "unknown"
}

/// Judge one measured stage. A stage is on-CPU when its CPU reaches 70% of wall time; a
/// sample kind is the main thread's when it reaches half the samples. Page-ins and disk
/// reads are process-wide and only suggest paging (other threads and the System page too),
/// so paging is returned only together with waiting samples, and a CPU time that says one
/// thing while the thread states say another is called out instead of guessed away.
func latencyClassifyStage(wallNs: UInt64, mainCpuNs: UInt64, processCpuNs: UInt64,
                          pageins: UInt64, diskReadBytes: UInt64,
                          runnableSamples: Int, waitingSamples: Int, totalSamples: Int) -> LatencyStageClass {
    guard wallNs > 0, totalSamples > 0 else { return .insufficient }
    let mainBusy = mainCpuNs >= wallNs * 7 / 10
    let waitingDominates = waitingSamples * 2 >= totalSamples
    if mainBusy && waitingDominates { return .contradiction }
    if mainBusy || processCpuNs >= wallNs * 7 / 10 { return .cpu }
    if waitingDominates && (pageins >= 256 || diskReadBytes >= 1 << 20) { return .paging }
    if runnableSamples * 2 >= totalSamples { return .cpuWait }
    return .unknown
}
#endif
