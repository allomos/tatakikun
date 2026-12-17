import UIKit
import TatakikunCore

// MARK: - Candidates

/// Gray for candidates that match only part of the letters (completions, corrections, prefixes).
private func color(for candidate: Candidate) -> UIColor { candidate.isExact ? .label : .secondaryLabel }

private func candidateButton(_ candidate: Candidate, selected: Bool) -> UIButton {
    var config = UIButton.Configuration.plain()
    config.attributedTitle = AttributedString(candidate.text, attributes: AttributeContainer([
        .font: UIFont.systemFont(ofSize: 20), .foregroundColor: color(for: candidate),
    ]))
    config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
    config.background.cornerRadius = 6
    config.background.backgroundColor = selected ? UIColor.systemBlue.withAlphaComponent(0.18) : .clear
    let button = UIButton(configuration: config)
    button.accessibilityLabel = candidate.text
    return button
}

/// The bar: the letters as typed, the first row of candidates in a strip that scrolls sideways,
/// and ⌄ / ⌃ to show or hide more.
final class CandidateBar: UIView {
    var onChoose: ((Int) -> Void)?
    var onToggle: (() -> Void)?
    var onToggleSingleCharacter: (() -> Void)?
    var onClipboard: (() -> Void)?
    var onChip: (() -> Void)?
    /// While nothing is typed: the clipboard button and the chip with the latest copy.
    private let tools = UIStackView()
    private let chip = UIButton(configuration: .tinted())
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let toggle = UIButton(type: .system)
    private let singleCharacter = UIButton(type: .system)
    private lazy var singleWidth = singleCharacter.widthAnchor.constraint(equalToConstant: 0)
    private lazy var singleHeight = singleCharacter.heightAnchor.constraint(equalToConstant: 0)
    /// A short line in place of the candidates (Ctrl+C without Full Access), until the next key.
    private let notice = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        notice.font = .systemFont(ofSize: 15)
        notice.textColor = .secondaryLabel
        notice.isHidden = true
        notice.accessibilityIdentifier = "notice"
        notice.translatesAutoresizingMaskIntoConstraints = false
        addSubview(notice)
        NSLayoutConstraint.activate([
            notice.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            notice.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            notice.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        let clipboard = UIButton(type: .system)
        clipboard.setImage(UIImage(systemName: "doc.on.clipboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)), for: .normal)
        clipboard.tintColor = .label
        clipboard.accessibilityIdentifier = "clipboard"
        clipboard.accessibilityLabel = "Clipboard"
        clipboard.addAction(UIAction { [weak self] _ in self?.onClipboard?() }, for: .touchUpInside)
        clipboard.widthAnchor.constraint(equalToConstant: 44).isActive = true
        chip.configuration?.cornerStyle = .capsule
        chip.configuration?.titleLineBreakMode = .byTruncatingTail
        chip.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        chip.accessibilityIdentifier = "clipChip"
        chip.addAction(UIAction { [weak self] _ in self?.onChip?() }, for: .touchUpInside)
        chip.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        tools.axis = .horizontal
        tools.alignment = .center
        tools.spacing = 4
        tools.addArrangedSubview(clipboard)
        tools.addArrangedSubview(chip)
        tools.isHidden = true
        tools.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tools)
        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            tools.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            tools.topAnchor.constraint(equalTo: topAnchor),
            tools.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        scroll.showsHorizontalScrollIndicator = false
        stack.axis = .horizontal
        stack.spacing = 2
        stack.alignment = .center
        toggle.titleLabel?.font = .systemFont(ofSize: 20)
        toggle.accessibilityIdentifier = "expand"
        toggle.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .touchUpInside)
        singleCharacter.accessibilityIdentifier = "singleCharacter"
        singleCharacter.addAction(UIAction { [weak self] _ in self?.onToggleSingleCharacter?() }, for: .touchUpInside)
        for v in [scroll, stack, singleCharacter, toggle] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        addSubview(singleCharacter)
        addSubview(toggle)
        scroll.addSubview(stack)
        bringSubviewToFront(tools)   // over the (empty) candidate strip, which would take its taps
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: singleCharacter.leadingAnchor),
            singleCharacter.trailingAnchor.constraint(equalTo: toggle.leadingAnchor),
            singleCharacter.centerYAnchor.constraint(equalTo: centerYAnchor),
            singleWidth,
            singleHeight,
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor),
            toggle.topAnchor.constraint(equalTo: topAnchor),
            toggle.bottomAnchor.constraint(equalTo: bottomAnchor),
            toggle.widthAnchor.constraint(equalToConstant: 44),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ row: [Candidate], input: String, selected: Int?, canExpand: Bool, expanded: Bool, singleOn: Bool) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, candidate) in row.enumerated() {
            let button = candidateButton(candidate, selected: i == selected)
            button.addAction(UIAction { [weak self] _ in self?.onChoose?(i) }, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
        scroll.contentOffset = .zero
        toggle.setTitle(expanded ? "⌃" : "⌄", for: .normal)
        toggle.isHidden = !canExpand && !expanded
        // While the filter is on, the button stays within reach even with only the typed letters left.
        showSingleCharacter(visible: !input.isEmpty && (expanded || singleOn), on: singleOn)
        notice.isHidden = true
    }

    private func showSingleCharacter(visible: Bool, on: Bool) {
        singleCharacter.isHidden = !visible
        // A compact chip in the middle of the bar, not a block filling its height.
        singleWidth.constant = visible ? 50 : 0
        singleHeight.constant = visible ? 32 : 0
        guard visible else { return }
        var config = on ? UIButton.Configuration.tinted() : .plain()
        config.attributedTitle = AttributedString("单字", attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14)]))
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6)
        singleCharacter.configuration = config
        singleCharacter.accessibilityValue = on ? "开启" : "关闭"
        if on { singleCharacter.accessibilityTraits.insert(.selected) }
        else { singleCharacter.accessibilityTraits.remove(.selected) }
    }

    func showNotice(_ text: String) {
        notice.text = text
        notice.isHidden = false
        tools.isHidden = true
    }

    /// Shows the clipboard button (when `visible`) with the chip for `chip` beside it.
    func showTools(_ visible: Bool, chip text: String?) {
        tools.isHidden = !visible || !notice.isHidden
        chip.isHidden = text == nil
        chip.configuration?.attributedTitle = text.map {
            AttributedString(ClipboardList.preview($0), attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15)]))
        }
    }
}

/// More candidates, shown in place of the keys: rows that wrap and scroll up and down.
final class CandidateGrid: UIView {
    var onChoose: ((Int, Int) -> Void)?
    private let scroll = UIScrollView()
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        for v in [scroll, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Every row but the bar; a row too wide for the screen scrolls sideways.
    func show(_ rows: [[Candidate]]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (r, row) in rows.enumerated().dropFirst() {
            let line = UIStackView()
            line.axis = .horizontal
            line.spacing = 2
            for (c, candidate) in row.enumerated() {
                let button = candidateButton(candidate, selected: false)
                button.addAction(UIAction { [weak self] _ in self?.onChoose?(r, c) }, for: .touchUpInside)
                line.addArrangedSubview(button)
            }
            let strip = UIScrollView()
            strip.showsHorizontalScrollIndicator = false
            strip.translatesAutoresizingMaskIntoConstraints = false
            line.translatesAutoresizingMaskIntoConstraints = false
            strip.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: strip.contentLayoutGuide.leadingAnchor),
                line.trailingAnchor.constraint(equalTo: strip.contentLayoutGuide.trailingAnchor),
                line.topAnchor.constraint(equalTo: strip.contentLayoutGuide.topAnchor),
                line.bottomAnchor.constraint(equalTo: strip.contentLayoutGuide.bottomAnchor),
                line.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor),
                strip.heightAnchor.constraint(equalToConstant: 42),
            ])
            stack.addArrangedSubview(strip)
            strip.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        scroll.contentOffset = .zero
    }
}
