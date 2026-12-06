import AppKit
import TatakikunCore

/// A floating, non-activating panel under the text: a horizontal bar of candidates that expands
/// downward into more rows, which scroll when there are more than fit.
final class CandidatePanel: NSPanel {
    let content = PanelContentView()
#if TATAKIKUN_DIAGNOSTICS
    weak var diagnosticsTrace: LatencyDiagnostics.Trace?
#endif

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = content
    }

    /// Shows the composer's candidates below `cursor` (a rectangle in screen coordinates);
    /// `onChoose` is called with the row and column of a clicked candidate, and
    /// `onToggleSingleCharacter` when the 单字 button is clicked.
    func show(_ composer: Composer, below cursor: NSRect, onChoose: @escaping (Int, Int) -> Void,
              onToggleSingleCharacter: @escaping () -> Void = {}) {
        guard composer.isComposing else { hide(); return }
#if TATAKIKUN_DIAGNOSTICS
        let trace = diagnosticsTrace
        let screenStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        let screen = NSScreen.screens.first { $0.frame.intersects(cursor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 10_000, height: 10_000)
#if TATAKIKUN_DIAGNOSTICS
        trace?.measure(\.panelPosition, since: screenStart)
        let layoutStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        content.update(composer, maxWidth: visible.width - 20)
        content.candidates.onChoose = onChoose
        content.onToggleSingleCharacter = onToggleSingleCharacter
        let size = content.frame.size
#if TATAKIKUN_DIAGNOSTICS
        trace?.measure(\.panelLayout, since: layoutStart)
        let positionStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        var origin = NSPoint(x: cursor.minX, y: cursor.minY - size.height - 4)
        if origin.y < visible.minY { origin.y = cursor.maxY + 4 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        let targetFrame = NSRect(origin: origin, size: size)
        let previousFrame = frame
#if TATAKIKUN_DIAGNOSTICS
        trace?.sample.panelMoved = previousFrame.origin != targetFrame.origin
        trace?.sample.panelExpanded = composer.isExpanded
#endif
        if previousFrame != targetFrame { setFrame(targetFrame, display: false) }
#if TATAKIKUN_DIAGNOSTICS
        trace?.measure(\.panelPosition, since: positionStart)
        let scrollStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        content.scrollToSelection()
#if TATAKIKUN_DIAGNOSTICS
        trace?.measure(\.panelScroll, since: scrollStart)
        let visibilityStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        let wasHidden = !isVisible
        if wasHidden { orderFrontRegardless() }
#if TATAKIKUN_DIAGNOSTICS
        trace?.sample.panelOpened = wasHidden
        trace?.measure(\.panelVisibility, since: visibilityStart)
#endif
    }

    func hide() { orderOut(nil) }
}

/// Solid colours keep the text contrast independent of the window behind the panel.
private struct CandidatePanelPalette {
    let background: NSColor
    let text: NSColor
    let secondaryText: NSColor

    init(_ appearance: NSAppearance) {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        background = Self.gray(dark ? 0.16 : 0.97)
        text = Self.gray(dark ? 0.96 : 0.12)
        secondaryText = Self.gray(dark ? 0.80 : 0.30)
    }

    var selection: NSColor {
        background.blended(withFraction: 0.16, of: .controlAccentColor) ?? background
    }

    private static func gray(_ white: CGFloat) -> NSColor {
        NSColor(srgbRed: white, green: white, blue: white, alpha: 1)
    }
}

/// The input as typed (with a hint when more candidates are available) above the candidate rows.
final class PanelContentView: NSView {
    let candidates = CandidateView()
    private let scroll = NSScrollView()
    private var header = ""
    private var hint = ""
    /// Called when the 单字 button is clicked. The button shows while the panel is expanded: 单字 mode
    /// is on when the button is filled with the accent colour, off when it is only outlined.
    var onToggleSingleCharacter: (() -> Void)?
    private var singleOn = false
    private var showsSingleButton = false
    private var singleButton = NSRect.zero

    static let headerHeight: CGFloat = 20
    static let maxVisibleRows = 6
    static let singleTitle = "单字"
    static let buttonHeight: CGFloat = 15

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        scroll.documentView = candidates
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ composer: Composer, maxWidth: CGFloat = 1000) {
        header = composer.input
        singleOn = composer.singleCharacterOnly
        // If there is no second row to open, keep the active toggle available in the folded panel.
        showsSingleButton = composer.isExpanded || (singleOn && !composer.canExpand && !composer.isMark)
        if composer.isExpanded {
            hint = "↑ 收起  Esc"
        } else {
            hint = (composer.canExpand ? "↓ 更多" : "") + (singleOn && !showsSingleButton ? "  单字" : "")
        }
        let rows = composer.visibleRows
        candidates.update(rows, selectedRow: composer.selectedRow, selectedColumn: composer.selectedColumn)
        let visibleHeight = CGFloat(min(max(rows.count, 1), Self.maxVisibleRows)) * CandidateView.rowHeight + 4
        let headerWidth = CandidateView.width(header + "    " + hint, CandidateView.smallFont)
            + (showsSingleButton ? Self.buttonWidth + 8 : 0) + 2 * CandidateView.padding
        let width = min(max(candidates.layoutSize.width, headerWidth, 160), maxWidth)
        setFrameSize(NSSize(width: width, height: Self.headerHeight + visibleHeight))
        scroll.frame = NSRect(x: 0, y: Self.headerHeight, width: width, height: visibleHeight)
        candidates.setFrameSize(NSSize(width: width, height: max(candidates.layoutSize.height, visibleHeight)))
        singleButton = showsSingleButton ? Self.buttonRect(in: width, hint: hint) : .zero
        needsDisplay = true
    }

    /// The 单字 button: its title with room to click beside it.
    static var buttonWidth: CGFloat { CandidateView.width(singleTitle, CandidateView.smallFont) + 12 }

    /// Where the button sits in a header `width` wide: at the right, left of the hint.
    static func buttonRect(in width: CGFloat, hint: String) -> NSRect {
        let hintWidth = CandidateView.width(hint, CandidateView.smallFont)
        return NSRect(x: width - CandidateView.padding - hintWidth - (hintWidth > 0 ? 10 : 0) - buttonWidth,
                      y: (headerHeight - buttonHeight) / 2, width: buttonWidth, height: buttonHeight)
    }

    override func mouseDown(with event: NSEvent) {
        guard showsSingleButton else { return }
        let p = convert(event.locationInWindow, from: nil)
        if singleButton.insetBy(dx: -4, dy: -2).contains(p) { onToggleSingleCharacter?() }
    }

    func scrollToSelection() {
        if let rect = candidates.selectedRect { candidates.scrollToVisible(rect.insetBy(dx: 0, dy: -2)) }
        else { candidates.scroll(.zero) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        candidates.needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let palette = CandidatePanelPalette(effectiveAppearance)
        palette.background.setFill()
        dirtyRect.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: CandidateView.smallFont, .foregroundColor: palette.secondaryText]
        (header as NSString).draw(at: NSPoint(x: CandidateView.padding, y: 4), withAttributes: attrs)
        let hintWidth = CandidateView.width(hint, CandidateView.smallFont)
        (hint as NSString).draw(at: NSPoint(x: bounds.width - hintWidth - CandidateView.padding, y: 4), withAttributes: attrs)
        if showsSingleButton { drawSingleButton(palette) }
    }

    /// The 单字 button is filled when the mode is on and outlined when it is off.
    private func drawSingleButton(_ palette: CandidatePanelPalette) {
        let path = NSBezierPath(roundedRect: singleButton, xRadius: 4, yRadius: 4)
        if singleOn {
            palette.text.setFill()
            path.fill()
        } else {
            palette.secondaryText.setStroke()
            path.stroke()
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: CandidateView.smallFont,
            .foregroundColor: singleOn ? palette.background : palette.secondaryText,
        ]
        let title = Self.singleTitle as NSString
        let size = title.size(withAttributes: attrs)
        title.draw(at: NSPoint(x: singleButton.midX - size.width / 2, y: singleButton.midY - size.height / 2),
                   withAttributes: attrs)
    }
}

/// Draws the candidate rows: "1 你好 中  2 にはお あ  …". The row holding the selection is numbered
/// 1–9 (the digit keys pick from it) and the selected candidate is highlighted.
final class CandidateView: NSView {
    private struct Cell { let rect: NSRect; let row: Int; let column: Int; let text: String; let tag: String; let partial: Bool }
    private var cells: [Cell] = []
    private var laidOutRows: [[Candidate]] = []
    private(set) var layoutSize = NSSize(width: 2 * CandidateView.padding, height: 4)
    private var selectedRow = 0
    private var selectedColumn = 0
    var onChoose: ((Int, Int) -> Void)?

    static let textFont = NSFont.systemFont(ofSize: 17)
    static let smallFont = NSFont.systemFont(ofSize: 10)
    static let padding: CGFloat = 8
    static let rowHeight: CGFloat = 30
    private static let numberSize = ("9" as NSString).size(withAttributes: [.font: smallFont])
    private static let tagWidths = Dictionary(uniqueKeysWithValues: CandidateKind.allCases.map {
        ($0, width($0.tag, smallFont))
    })

    override var isFlipped: Bool { true }

    static func width(_ s: String, _ font: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }

    var selectedRect: NSRect? { cells.first { $0.row == selectedRow && $0.column == selectedColumn }?.rect }

    func update(_ rows: [[Candidate]], selectedRow: Int, selectedColumn: Int) {
        self.selectedRow = selectedRow
        self.selectedColumn = selectedColumn
        needsDisplay = true
        guard laidOutRows != rows else { return }
        laidOutRows = rows
        cells.removeAll(keepingCapacity: true)
        var maxX: CGFloat = 0
        for (r, row) in rows.enumerated() {
            var x = Self.padding
            let y = CGFloat(r) * Self.rowHeight + 2
            for (c, cand) in row.enumerated() {
                let w = ceil(Self.numberSize.width) + 4 + Self.width(cand.text, Self.textFont) + 3
                    + Self.tagWidths[cand.kind, default: 0] + 14
                cells.append(Cell(rect: NSRect(x: x, y: y, width: w, height: Self.rowHeight), row: r, column: c,
                                  text: cand.text, tag: cand.kind.tag, partial: !cand.isExact))
                x += w
            }
            maxX = max(maxX, x)
        }
        layoutSize = NSSize(width: maxX + Self.padding, height: CGFloat(rows.count) * Self.rowHeight + 4)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let cell = cells.first(where: { $0.rect.contains(p) }) { onChoose?(cell.row, cell.column) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let palette = CandidatePanelPalette(effectiveAppearance)
        let secondary: [NSAttributedString.Key: Any] = [.font: Self.smallFont, .foregroundColor: palette.secondaryText]
        let selection = palette.selection
        for cell in cells where cell.rect.intersects(dirtyRect) {
            if cell.row == selectedRow && cell.column == selectedColumn {
                selection.setFill()
                NSBezierPath(roundedRect: cell.rect.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
            }
            var x = cell.rect.minX + 6
            let mid = cell.rect.midY
            let number = cell.row == selectedRow ? "\(cell.column + 1)" : ""
            let numberSize = Self.numberSize
            (number as NSString).draw(at: NSPoint(x: x, y: mid - numberSize.height / 2), withAttributes: secondary)
            x += numberSize.width + 4
            let color = cell.partial ? palette.secondaryText : palette.text
            let main: [NSAttributedString.Key: Any] = [.font: Self.textFont, .foregroundColor: color]
            let textSize = (cell.text as NSString).size(withAttributes: main)
            (cell.text as NSString).draw(at: NSPoint(x: x, y: mid - textSize.height / 2), withAttributes: main)
            x += textSize.width + 3
            (cell.tag as NSString).draw(at: NSPoint(x: x, y: mid - 2), withAttributes: secondary)
        }
    }
}

extension PanelContentView {
    /// Renders the panel for `composer` into a PNG file (for checking the layout without a screen).
    static func snapshot(_ composer: Composer, to url: URL, appearance: NSAppearance.Name = .aqua) throws {
        let view = PanelContentView()
        view.appearance = NSAppearance(named: appearance)
        view.update(composer)
        view.scrollToSelection()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
