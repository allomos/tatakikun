#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import TatakikunCore

// Synchronous view of one edit for the TSF client. Strings are valid only during the callback.
public typealias WindowsEdit = @convention(c) (
    UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>, Int32, Int32, Int32
) -> Void
public typealias WindowsCandidate = @convention(c) (
    UnsafeMutableRawPointer?, Int32, Int32, UnsafePointer<CChar>
) -> Void

@_cdecl("ttk_windows_edit")
public func ttk_windows_edit(
    _ handle: UnsafeMutableRawPointer, _ command: Int32, _ scalar: UInt32,
    _ row: Int32, _ column: Int32, _ before: UnsafePointer<CChar>?,
    _ historyPath: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?,
    _ edit: WindowsEdit, _ candidate: WindowsCandidate
) -> Int32 {
    let keyboard = Unmanaged<Keyboard>.fromOpaque(handle).takeUnretainedValue()
    let composer = keyboard.composer
    composer.offersMarks = true
    keyboard.before = before.map { String(cString: $0) }
    // The TSF DLL runs in multiple application processes. Its client holds the history
    // file lock while we reload and record, so an edit cannot overwrite another app's choices.
    composer.engine.history = UserHistory(url: historyPath.map { URL(fileURLWithPath: String(cString: $0)) })
    let result: ComposerUpdate
    switch command {
    case 12:
        result = composer.choose(row: Int(row), column: Int(column))
    case 13:
        let commit = composer.finish()
        composer.engine.forgetRecent()
        result = ComposerUpdate(handled: commit != nil, commit: commit)
    case 14:
        composer.reset()
        composer.engine.forgetRecent()
        result = ComposerUpdate(handled: false)
    default:
        result = composer.handle(bridgeKey(command, scalar))
    }
    func report(_ commit: UnsafePointer<CChar>?) {
        composer.markedText.withCString {
            edit(context, commit, $0, Int32(result.deleteBefore),
                 Int32(composer.selectedRow), Int32(composer.selectedColumn))
        }
    }
    if let commit = result.commit { commit.withCString(report) } else { report(nil) }
    for (row, items) in composer.visibleRows.enumerated() {
        for (column, item) in items.enumerated() {
            item.text.withCString { candidate(context, Int32(row), Int32(column), $0) }
        }
    }
    return result.handled ? 1 : 0
}
