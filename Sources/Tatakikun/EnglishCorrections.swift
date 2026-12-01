import Dispatch

/// At most one spell-check call runs at a time. Skip work for intermediate keystrokes if a
/// newer one is already waiting, and keep the AppKit input and panel callbacks on the main queue.
final class EnglishCorrections {
    static let shared = EnglishCorrections()

    private let queue = DispatchQueue(label: "com.tatakikun.english-corrections", qos: .userInitiated)
    private var pending: DispatchWorkItem?

    func schedule(_ lookup: @escaping () -> [String], completion: @escaping ([String]) -> Void) {
        pending?.cancel()
        let work = DispatchWorkItem {
            let corrections = lookup()
            DispatchQueue.main.async { completion(corrections) }
        }
        pending = work
        queue.asyncAfter(deadline: .now() + .milliseconds(20), execute: work)
    }
}
