import UIKit

/// Key styling for the compact typing layout.
@MainActor
private enum KeyboardKey {
    static func make(title: String? = nil, systemImage: String? = nil, label: String? = nil, isFunction: Bool = true) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        if let systemImage { configuration.image = UIImage(systemName: systemImage) }
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = isFunction ? .systemFont(ofSize: 16) : .systemFont(ofSize: 22)
            return attributes
        }
        configuration.background.backgroundColor = isFunction ? functionKeyColor : characterKeyColor
        configuration.background.cornerRadius = 8
        let button = UIButton(configuration: configuration)
        button.configurationUpdateHandler = { button in
            button.configuration?.background.backgroundColor = button.isHighlighted
                ? (isFunction ? characterKeyColor : functionKeyColor)
                : (isFunction ? functionKeyColor : characterKeyColor)
        }
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.25
        button.layer.shadowRadius = 0
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.accessibilityLabel = label ?? title
        button.titleLabel?.minimumScaleFactor = 0.65
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.accessibilityTraits.insert(.keyboardKey)
        return button
    }

    static let characterKeyColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white
    }
    static let functionKeyColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.67, green: 0.70, blue: 0.74, alpha: 1)
    }
}

/// A plain QWERTY / numbers layout so the keyboard types without Full Access.
final class TypingKeysView: UIView {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    private var deleteTask: Task<Void, Never>?
    var returnKeyTitle = String(localized: "return") {
        didSet {
            returnButton?.configuration?.title = returnKeyTitle
            returnButton?.accessibilityLabel = returnKeyTitle
        }
    }

    private enum Page { case letters, numbers, symbols }
    private enum Key {
        case character(String)
        case shift, delete, page(Page), space, returnKey
    }

    private var page = Page.letters
    private var shifted = false { didSet { updateShift() } }
    private var rows: [[(key: Key, button: UIButton, weight: CGFloat)]] = []
    private weak var returnButton: UIButton?

    override init(frame: CGRect) {
        super.init(frame: frame)
        semanticContentAttribute = .forceLeftToRight
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func layout(for page: Page) -> [[(Key, CGFloat)]] {
        func characters(_ text: String) -> [(Key, CGFloat)] { text.map { (.character(String($0)), 1) } }
        let bottom: [(Key, CGFloat)] = [
            (.page(page == .letters ? .numbers : .letters), 2.25),
            (.space, 5.5), (.returnKey, 2.25),
        ]
        switch page {
        case .letters:
            return [characters("qwertyuiop"), characters("asdfghjkl"),
                    [(.shift, 1.5)] + characters("zxcvbnm") + [(.delete, 1.5)], bottom]
        case .numbers:
            return [characters("1234567890"), characters("-/:;()$&@\""),
                    [(.page(.symbols), 1.5)] + characters(".,?!'") + [(.delete, 1.5)], bottom]
        case .symbols:
            return [characters("[]{}#%^*+="), characters("_\\|~<>€£¥•"),
                    [(.page(.numbers), 1.5)] + characters(".,?!'") + [(.delete, 1.5)], bottom]
        }
    }

    /// A held delete key must never keep editing the document after a mode, page or window change.
    func stopDeleting() {
        deleteTask?.cancel()
        deleteTask = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopDeleting() }
    }

    func reset() {
        stopDeleting()
        if shifted { shifted = false }
        if page != .letters {
            page = .letters
            rebuild()
        }
    }

    private func sendText(_ text: String) {
        UIDevice.current.playInputClick()
        onText?(text)
    }

    private func delete() {
        UIDevice.current.playInputClick()
        onDelete?()
    }

    /// Short taps and VoiceOver activations use primaryActionTriggered. Recognizing a hold cancels
    /// the button tap, so lifting the finger after repeat does not delete an extra character.
    @objc private func holdDelete(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            stopDeleting()
            guard window != nil, !isHidden, recognizer.view?.superview === self else { return }
            delete()
            deleteTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                    guard let self, self.window != nil, !self.isHidden, !Task.isCancelled else { return }
                    self.delete()
                }
            }
        case .changed:
            if let button = recognizer.view, !button.bounds.insetBy(dx: -10, dy: -10).contains(recognizer.location(in: button)) {
                stopDeleting()
            }
        default:
            stopDeleting()
        }
    }

    private func rebuild() {
        stopDeleting()
        subviews.forEach { $0.removeFromSuperview() }
        rows = layout(for: page).map { row in
            row.map { key, weight in (key, button(for: key), weight) }
        }
        rows.flatMap { $0 }.forEach { addSubview($0.button) }
        updateShift()
        setNeedsLayout()
    }

    private func button(for key: Key) -> UIButton {
        switch key {
        case let .character(text):
            let button = KeyboardKey.make(title: text, isFunction: false)
            button.accessibilityIdentifier = "keyboard.key.\(text)"
            button.addAction(UIAction { [weak self] _ in self?.type(text) }, for: .primaryActionTriggered)
            return button
        case .shift:
            let button = KeyboardKey.make(systemImage: "shift", label: String(localized: "Shift"))
            button.accessibilityIdentifier = "keyboard.shift"
            button.addAction(UIAction { [weak self] _ in self?.shifted.toggle() }, for: .primaryActionTriggered)
            return button
        case .delete:
            let button = KeyboardKey.make(systemImage: "delete.left", label: String(localized: "Delete"))
            button.accessibilityIdentifier = "keyboard.delete"
            button.addAction(UIAction { [weak self] _ in self?.delete() }, for: .primaryActionTriggered)
            let press = UILongPressGestureRecognizer(target: self, action: #selector(holdDelete(_:)))
            press.minimumPressDuration = 0.45
            button.addGestureRecognizer(press)
            return button
        case let .page(target):
            let title = switch target {
            case .letters: "ABC"
            case .numbers: "123"
            case .symbols: "#+="
            }
            let button = KeyboardKey.make(title: title)
            button.accessibilityIdentifier = switch target {
            case .letters: "keyboard.letters"
            case .numbers: "keyboard.123"
            case .symbols: "keyboard.symbols"
            }
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                shifted = false
                page = target
                rebuild()
                UIAccessibility.post(notification: .layoutChanged, argument: rows.first?.first?.button)
            }, for: .primaryActionTriggered)
            return button
        case .space:
            let button = KeyboardKey.make(title: String(localized: "space"), isFunction: false)
            button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .systemFont(ofSize: 16)
                return attributes
            }
            button.accessibilityIdentifier = "keyboard.space"
            button.addAction(UIAction { [weak self] _ in self?.sendText(" ") }, for: .primaryActionTriggered)
            return button
        case .returnKey:
            let button = KeyboardKey.make(title: returnKeyTitle)
            button.accessibilityIdentifier = "keyboard.return"
            button.addAction(UIAction { [weak self] _ in self?.sendText("\n") }, for: .primaryActionTriggered)
            returnButton = button
            return button
        }
    }

    private func type(_ text: String) {
        sendText(shifted ? text.uppercased() : text)
        if shifted { shifted = false }
    }

    private func updateShift() {
        for row in rows {
            for entry in row {
                switch entry.key {
                case let .character(text) where page == .letters:
                    let shown = shifted ? text.uppercased() : text
                    entry.button.configuration?.title = shown
                    entry.button.accessibilityLabel = shown
                case .shift:
                    entry.button.configuration?.image = UIImage(systemName: shifted ? "shift.fill" : "shift")
                    entry.button.accessibilityTraits = shifted ? [.button, .keyboardKey, .selected] : [.button, .keyboardKey]
                default:
                    break
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let spacing: CGFloat = bounds.width < 360 ? 4 : 5
        let rowGap: CGFloat = bounds.height < 195 ? 5 : 10
        let area = bounds.insetBy(dx: 3, dy: 5)
        guard area.width > spacing * 9, area.height > rowGap * 3 else { return }
        let rowHeight = (area.height - rowGap * 3) / 4
        // Share the width of the top ten keys. Center the second row and fill the two lower rows.
        let unit = (area.width - spacing * 9) / 10
        for (index, row) in rows.enumerated() {
            let gaps = spacing * CGFloat(row.count - 1)
            let weight = row.reduce(CGFloat.zero) { $0 + $1.weight }
            let keyWidth = index < 2 ? unit : (area.width - gaps) / weight
            var x = area.midX - (keyWidth * weight + gaps) / 2
            let y = area.minY + CGFloat(index) * (rowHeight + rowGap)
            for entry in row {
                let width = entry.weight * keyWidth
                entry.button.frame = CGRect(x: x, y: y, width: width, height: rowHeight)
                x += width + spacing
            }
        }
    }
}
