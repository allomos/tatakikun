import Foundation

// Reads a Tatakikun latency snapshot CSV without a fixed column list: newer formats append
// their columns at the end, so format 2 files and future ones must parse the same way.
// Usage: latency-csv <snapshot.csv> [--column NAME]
// Prints a summary (and the slow key's split by stage), or every row's value for --column.

@main
enum LatencyCsv {
    private static let stageColumns = ["compose", "commit", "marked_text", "cursor", "panel"]

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let paths = args.filter { !$0.hasPrefix("--") }
        guard !paths.isEmpty else {
            fail("usage: latency-csv <snapshot.csv>… [--column NAME]", code: 2)
        }
        for path in paths { read(path, args: args) }
    }

    private static func read(_ path: String, args: [String]) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            fail("cannot read \(path)")
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count >= 3 else { fail("\(path): expected a header, a column line and at least one row") }
        let meta = metadata(in: lines[0])
        guard let declared = meta["format"], let format = Int(declared) else {
            fail("\(path): header has no usable format=")
        }
        guard format >= 2 else { fail("\(path): format \(format) is not readable") }
        let columns = lines[1].split(separator: ",").map(String.init)
        guard columns.first == "sequence" else { fail("\(path): column line does not start with sequence") }
        var rows: [[String]] = []
        for line in lines.dropFirst(2) {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == columns.count else {
                fail("\(path): row has \(fields.count) fields, the column line has \(columns.count)")
            }
            rows.append(fields)
        }
        guard !rows.isEmpty else { fail("\(path): no data rows") }
        print("format=\(format) columns=\(columns.count) rows=\(rows.count)")
        for key in ["trigger", "trigger_sequence", "window_end_unix_ms", "coverage_ns", "ring_truncated", "file_truncated"]
        where meta[key] != nil {
            print("\(key)=\(meta[key]!)")
        }
        if let wanted = columnRequested(in: args) {
            guard columns.contains(wanted) else { fail("no column named \(wanted)") }
            for row in rows { print("\(row[0]) \(row[index(of: wanted, in: columns)!])") }
            return
        }
        if let trigger = meta["trigger_sequence"], trigger != "-" {
            guard let row = rows.first(where: { $0[0] == trigger }) else {
                fail("trigger row \(trigger) is missing")
            }
            print("trigger row \(trigger):")
            for column in ["wall_ns", "cpu_ns", "compose_ns", "compose_cpu_ns", "panel_ns"]
            where columns.contains(column) {
                let value = UInt64(row[index(of: column, in: columns)!]) ?? 0
                print("  \(column)=\(Double(value) / 1_000_000) ms")
            }
            if columns.contains("compose_class") {
                print("  compose_class=\(row[index(of: "compose_class", in: columns)!])")
                for column in ["compose_proc_cpu_ns", "compose_pageins", "compose_disk_read_bytes",
                               "compose_main_runnable_samples", "compose_main_waiting_samples"]
                where columns.contains(column) {
                    print("  \(column)=\(row[index(of: column, in: columns)!])")
                }
            }
        }
        let biggest = rows.max { number($0, "wall_ns", columns) < number($1, "wall_ns", columns) }!
        let stages = stageColumns.filter { columns.contains("\($0)_ns") }
            .map { "\($0)=\(number(biggest, "\($0)_ns", columns) / 1_000_000) ms" }
        print("slowest row \(biggest[0]): wall=\(number(biggest, "wall_ns", columns) / 1_000_000) ms " + stages.joined(separator: " "))
    }

    private static func columnRequested(in args: [String]) -> String? {
        guard let position = args.firstIndex(of: "--column"), position + 1 < args.count else { return nil }
        return args[position + 1]
    }

    private static func index(of name: String, in columns: [String]) -> Int? { columns.firstIndex(of: name) }

    private static func number(_ row: [String], _ column: String, _ columns: [String]) -> UInt64 {
        guard let at = index(of: column, in: columns) else { return 0 }
        return UInt64(row[at]) ?? 0
    }

    private static func metadata(in line: Substring) -> [String: String] {
        var meta: [String: String] = [:]
        for token in line.split(separator: " ") {
            let parts = token.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            meta[String(parts[0])] = String(parts[1])
        }
        return meta
    }

    private static func fail(_ message: String, code: Int32 = 1) -> Never {
        FileHandle.standardError.write(Data("latency-csv: \(message)\n".utf8))
        exit(code)
    }
}
