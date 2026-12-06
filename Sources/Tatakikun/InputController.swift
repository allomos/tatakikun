import AppKit
import InputMethodKit
import TatakikunCore

/// Maps a key event to the composer's keys; nil for events the input method leaves alone.
func composerKey(for event: NSEvent) -> Key? {
    guard event.type == .keyDown else { return nil }
    if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return nil }
    switch event.keyCode {
    case 51: return .backspace
    case 53: return .escape
    case 49: return .space
    case 36, 76: return .enter
    case 48: return .tab
    case 123: return .left
    case 124: return .right
    case 125: return .down
    case 126: return .up
    default: break
    }
    guard let c = event.characters?.first else { return nil }
    if c.isASCII, c.isLetter { return .letter(c) }
    if let n = c.wholeNumberValue, c.isASCII { return .digit(n) }
    if c.isPunctuation || c.isSymbol || c.isNumber { return .other(c) }
    return nil
}

/// One controller per client text field; InputMethodKit creates it by this Objective-C name.
@objc(TatakikunInputController)
final class InputController: IMKInputController {
    private lazy var composer: Composer = {
        let composer = Composer(engine: TatakikunApp.engine)
        composer.offersMarks = true
        composer.scheduleEnglishCorrections = EnglishCorrections.shared.schedule
        return composer
    }()

#if TATAKIKUN_DIAGNOSTICS
    private var keyTrace: LatencyDiagnostics.Trace?
#endif

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? (IMKTextInput & NSObjectProtocol), let key = composerKey(for: event) else {
            if composer.isComposing, let client = sender as? (IMKTextInput & NSObjectProtocol), event?.type == .keyDown {
                // A shortcut (⌘, ⌃, ⌥) while composing: insert what is typed first.
                if let text = composer.finish() { client.insertText(text, replacementRange: Self.noRange) }
                refresh(client)
            }
            return false
        }
#if TATAKIKUN_DIAGNOSTICS
        let recorder = LatencyDiagnostics.shared
        let previousTrace = keyTrace
        let trace = recorder.begin()
        keyTrace = trace
        defer {
            keyTrace = previousTrace
            if let trace { recorder.record(trace.finish()) }
        }
        let composeStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        composer.textBeforeCursor = { [weak client] in client.flatMap(Self.textBeforeCursor) }
        composer.onCandidatesChanged = { [weak self, weak client] in
            if let self, let client { self.refreshPanel(client) }
        }
        let update = composer.handle(key)
#if TATAKIKUN_DIAGNOSTICS
        trace?.measure(\.compose, since: composeStart)
        let commitStart = trace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        if let text = update.commit { client.insertText(text, replacementRange: Self.replacing(update.deleteBefore, in: client)) }
#if TATAKIKUN_DIAGNOSTICS
        trace?.measure(\.commit, since: commitStart)
#endif
        refresh(client)
        return update.handled
    }

    /// The last few characters before the cursor; nil when the application does not tell.
    static func textBeforeCursor(_ client: IMKTextInput & NSObjectProtocol) -> String? {
        let selection = client.selectedRange()
        guard selection.location != NSNotFound else { return nil }
        guard selection.location > 0 else { return "" }
        let length = min(selection.location, 4)
        return client.attributedSubstring(from: NSRange(location: selection.location - length, length: length))?.string
    }

    override func commitComposition(_ sender: Any!) {
        guard let client = sender as? (IMKTextInput & NSObjectProtocol) else { return }
        if let text = composer.finish() { client.insertText(text, replacementRange: Self.noRange) }
        refresh(client)
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        TatakikunApp.panel.hide()
        // Another text field or app: what was typed here says nothing about the next word there.
        TatakikunApp.engine.forgetRecent()
        super.deactivateServer(sender)
    }

    /// The input menu (in the menu bar): each installed language with a check mark when it gives
    /// candidates; choosing one turns it on or off at once. The last one on cannot be turned off.
    override func menu() -> NSMenu! {
        let menu = NSMenu()
        let title = NSMenuItem(title: "Input languages", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let off = TatakikunApp.turnedOff
        let on = TatakikunApp.languageNames.filter { !off.contains($0.language) }
        for (language, name) in TatakikunApp.languageNames {
            let item = NSMenuItem(title: name, action: #selector(toggleLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            item.state = off.contains(language) ? .off : .on
            item.isEnabled = !(on.count == 1 && on[0].language == language)
            menu.addItem(item)
        }
#if TATAKIKUN_DIAGNOSTICS
        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let buildLabel = NSMenuItem(title: "Tatakikun \(version) · Diagnostics build \(build)",
                                   action: nil, keyEquivalent: "")
        buildLabel.isEnabled = false
        menu.addItem(buildLabel)
        let diagnostics = NSMenuItem(title: "Latency Diagnostics", action: #selector(toggleLatencyDiagnostics(_:)), keyEquivalent: "")
        diagnostics.target = self
        diagnostics.state = LatencyDiagnostics.shared.enabled ? .on : .off
        menu.addItem(diagnostics)
        if LatencyDiagnostics.shared.enabled {
            let save = NSMenuItem(title: "Save Last 30 Seconds", action: #selector(saveLatencySnapshot(_:)), keyEquivalent: "")
            save.target = self
            menu.addItem(save)
        }
#endif
        return menu
    }

#if TATAKIKUN_DIAGNOSTICS
    @objc func toggleLatencyDiagnostics(_ sender: Any?) { LatencyDiagnostics.shared.enabled.toggle() }

    @objc func saveLatencySnapshot(_ sender: Any?) {
        let status = LatencySnapshotStatus.shared
        let request = LatencyDiagnostics.shared.save { result in
            switch result {
            case let .success(url): status.show("Snapshot saved", detail: url.path)
            case .failure: status.show("Snapshot could not be saved", detail: "Check the Tatakikun diagnostics folder.")
            }
        }
        switch request {
        case .accepted: status.show("Saving latency snapshot…")
        case .busy: status.show("A latency snapshot is already being collected or saved.")
        case .noData: status.show("No recent keys to save", detail: "Type a few keys with Tatakikun and try again.")
        case .disabled: status.show("Latency diagnostics are off.")
        }
    }
#endif

    /// InputMethodKit sends a menu action with a dictionary holding the item, AppKit with the item itself.
    @objc func toggleLanguage(_ sender: Any?) {
        let item = sender as? NSMenuItem ?? (sender as? [String: Any])?[kIMKCommandMenuItemName] as? NSMenuItem
        guard let name = item?.representedObject as? String, let language = LanguagePacks.Language(rawValue: name) else { return }
        var off = TatakikunApp.turnedOff
        if off.contains(language) { off.remove(language) } else { off.insert(language) }
        guard TatakikunApp.languageNames.contains(where: { !off.contains($0.language) }) else { return }
        TatakikunApp.turnedOff = off
    }

    static let noRange = NSRange(location: NSNotFound, length: NSNotFound)

    /// The range of the `count` characters before the cursor, to replace with the inserted text.
    static func replacing(_ count: Int, in client: IMKTextInput & NSObjectProtocol) -> NSRange {
        let selection = client.selectedRange()
        guard count > 0, selection.location != NSNotFound, selection.location >= count else { return noRange }
        return NSRange(location: selection.location - count, length: count + selection.length)
    }

    /// Shows the typed letters underlined in the document and the candidates under them.
    private func refresh(_ client: IMKTextInput & NSObjectProtocol) {
#if TATAKIKUN_DIAGNOSTICS
        let markedStart = keyTrace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        guard composer.isComposing else {
            client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: Self.noRange)
#if TATAKIKUN_DIAGNOSTICS
            keyTrace?.measure(\.markedText, since: markedStart)
            let panelStart = keyTrace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
            TatakikunApp.panel.hide()
#if TATAKIKUN_DIAGNOSTICS
            keyTrace?.measure(\.panel, since: panelStart)
            keyTrace?.measure(\.panelVisibility, since: panelStart)
#endif
            return
        }
        let marked = NSAttributedString(string: composer.markedText, attributes: [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        client.setMarkedText(marked, selectionRange: NSRange(location: composer.markedText.utf16.count, length: 0),
                             replacementRange: Self.noRange)
#if TATAKIKUN_DIAGNOSTICS
        keyTrace?.measure(\.markedText, since: markedStart)
#endif
        refreshPanel(client)
    }

    private func refreshPanel(_ client: IMKTextInput & NSObjectProtocol) {
#if TATAKIKUN_DIAGNOSTICS
        let cursorStart = keyTrace.map { _ in LatencyDiagnostics.Timing.now() }
#endif
        var cursor = NSRect.zero
        client.attributes(forCharacterIndex: 0, lineHeightRectangle: &cursor)
#if TATAKIKUN_DIAGNOSTICS
        keyTrace?.measure(\.cursor, since: cursorStart)
        let panelStart = keyTrace.map { _ in LatencyDiagnostics.Timing.now() }
        let previousTrace = TatakikunApp.panel.diagnosticsTrace
        TatakikunApp.panel.diagnosticsTrace = keyTrace
        defer { TatakikunApp.panel.diagnosticsTrace = previousTrace }
#endif
        TatakikunApp.panel.show(composer, below: cursor, onChoose: { [weak self, weak client] row, column in
            guard let self, let client else { return }
            let update = self.composer.choose(row: row, column: column)
            if let text = update.commit { client.insertText(text, replacementRange: Self.noRange) }
            self.refresh(client)
        }, onToggleSingleCharacter: { [weak self, weak client] in
            // The panel's 单字 button: the letters stay typed, the candidates change to single
            // characters, and the panel stays as open as it was.
            guard let self, let client else { return }
            self.composer.toggleSingleCharacter()
            self.refresh(client)
        })
#if TATAKIKUN_DIAGNOSTICS
        keyTrace?.measure(\.panel, since: panelStart)
#endif
    }
}
