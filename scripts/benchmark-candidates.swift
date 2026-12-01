import AppKit
import TatakikunCore

/// Measures each prefix a typist produces, including short prefixes, typos and long sentences.
@main
enum CandidateBenchmark {
    static let words = [
        "nihaoma", "wozaixuexi", "chongqizhiqian", "zhongguorenmin", "wozaijua",
        "nihaoo", "nihoa", "nhao", "zhogn", "kinoutabeta", "arigatougozaimasu",
        "uneishitemasu", "sute-tasu", "computer", "responsiveness", "cancion",
        "bonjour", "namaste", "bhalobasha", "7abibi", "sa3eed", "xqzr", "maru",
    ]

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 4, let repeats = Int(args[2]), repeats > 0,
              ["panel", "engine", "parity"].contains(args[3]) else {
            FileHandle.standardError.write(Data("Usage: benchmark-candidates <packs> <repeats> panel|engine|parity [--app-qos] [--thread-cpu]\n".utf8))
            exit(2)
        }
        if args.contains("--app-qos") {
            precondition(pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0) == 0)
        }
        let engine = try Engine(packFolders: [URL(fileURLWithPath: args[1])])
        let composer = Composer(engine: engine)
        let mode = args[3]
        let recordCPU = args.contains("--thread-cpu")
        let panel = mode == "panel" ? PanelContentView() : nil
#if DEFER_CORRECTIONS
        if panel != nil { composer.scheduleEnglishCorrections = EnglishCorrections.shared.schedule }
#endif

        // One warm-up pass, except for output comparison. Output excludes startup, logging and
        // async spelling replies. The app's original spell-check waits are included.
        for run in 0..<(mode == "parity" ? repeats : repeats + 1) {
            let report = mode == "parity" || run > 0
            for word in words {
                _ = composer.finish()
                var prefix = ""
                for char in word {
                    prefix.append(char)
                    if let panel {
                        let key: Key
                        if let digit = char.wholeNumberValue {
                            key = .digit(digit)
                        } else {
                            key = char.isLetter ? .letter(char) : .other(char)
                        }
                        let startCPU = recordCPU ? clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) : 0
                        let start = DispatchTime.now().uptimeNanoseconds
                        _ = composer.handle(key)
                        let composed = DispatchTime.now().uptimeNanoseconds
                        if composer.isComposing { panel.update(composer) }
                        let end = DispatchTime.now().uptimeNanoseconds
                        if report {
                            let timing = "\(prefix) \(composed - start) \(end - composed)"
                            if recordCPU {
                                print(timing, clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - startCPU)
                            } else {
                                print(timing)
                            }
                        }
                    } else {
                        let start = DispatchTime.now().uptimeNanoseconds
                        let result = engine.candidates(for: prefix)
                        let end = DispatchTime.now().uptimeNanoseconds
                        if mode == "parity" {
                            print(prefix)
                            for row in [result.firstRow, result.more] {
                                for candidate in row { print(candidate) }
                                print("--")
                            }
                        } else if report {
                            print("\(prefix) \(end - start) 0")
                        }
                    }
                }
            }
        }
    }
}
