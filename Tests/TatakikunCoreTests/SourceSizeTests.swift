import Foundation
import XCTest

final class SourceSizeTests: XCTestCase {
    func testSourceFilesStayWithinTheirLineLimit() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settingsURL = root.appendingPathComponent(".allomos/taskbag/project.json")
        let settings = try? JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
        let fileSize = settings?["file_size"] as? [String: Any]
        let limit = fileSize?["limit_lines"] as? Int ?? 1000
        let legacyLimits = ["iOS/Keyboard/KeyboardView.swift": 1011]

        // These directories contain project sources. Generated assets, Gradle wrappers and tests
        // live elsewhere. The Android shell test lives alongside the build scripts.
        let directories = ["Sources", "iOS/App", "iOS/Keyboard", "android/app/src/main/java",
                           "android/app/src/main/cpp", "scripts"]
        let extensions: Set<String> = ["swift", "kt", "c", "cpp", "h", "sh"]
        for directory in directories {
            let folder = root.appendingPathComponent(directory)
            let files = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            for file in files.sorted() where file != "test-android.sh" {
                let url = folder.appendingPathComponent(file)
                guard extensions.contains(url.pathExtension) else { continue }
                let path = "\(directory)/\(file)"
                let source = try String(contentsOf: url, encoding: .utf8)
                let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
                    - (source.last?.isNewline == true ? 1 : 0)
                let allowed = max(limit, legacyLimits[path] ?? limit)
                XCTAssertLessThanOrEqual(lines, allowed, "\(path): see alm guide file-size")
            }
        }
    }
}
