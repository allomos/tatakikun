#if TATAKIKUN_DIAGNOSTICS
import AppKit

/// Feedback for manual saves that neither takes focus nor interrupts typing.
final class LatencySnapshotStatus {
    static let shared = LatencySnapshotStatus()
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    private var dismissal: DispatchWorkItem?

    func show(_ title: String, detail: String? = nil) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        dismissal?.cancel()
        let label = NSTextField(wrappingLabelWithString: [title, detail].compactMap { $0 }.joined(separator: "\n"))
        label.font = .systemFont(ofSize: 13)
        let width = min(screen.visibleFrame.width - 32, 480)
        let labelWidth = width - 24
        let height = ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: labelWidth, height: 400)).height ?? 32) + 24
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        label.frame = NSRect(x: 12, y: 12, width: labelWidth, height: height - 24)
        content.addSubview(label)
        panel.contentView = content
        panel.backgroundColor = .windowBackgroundColor
        panel.level = .floating
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setFrame(NSRect(x: screen.visibleFrame.maxX - width - 16, y: screen.visibleFrame.maxY - height - 16,
                              width: width, height: height), display: true)
        panel.orderFrontRegardless()
        let hide = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        dismissal = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(detail == nil ? 4 : 8), execute: hide)
    }
}
#endif
