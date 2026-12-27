import StickerizeKit
import UIKit
import UniformTypeIdentifiers

/// A sticker grid with an optional typing page. Text goes directly to the host document. Images are
/// copied locally for the user to paste. Only this image-copy step requires Full Access.
/// The grid decodes cell-sized thumbnails and never links Vision.
final class KeyboardViewController: UIInputViewController {
    private let store = StickerStore.makeDefault()
    private var library = StickerLibrary()
    /// The folder shown (nil for all stickers).
    private var scope: UUID?
    /// Keep only the last token while a match is visible, so the × can dismiss it without another proxy read.
    private var matchedWord: String?
    /// The typed word whose matches the user dismissed; it isn't matched again until a different word is typed.
    private var dismissedWord: String?
    /// What the grid shows.
    private var stickers: [Sticker] = []
    private var observer: StickerChangeObserver?
    private let thumbnails = NSCache<NSUUID, UIImage>()

    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    /// Centred over the grid when there are no stickers.
    private let messageLabel = UILabel()
    /// Keep all of the grid available when copy is disabled.
    private let copyLock = UIImageView(image: UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14)))
    private let statusButton = UIButton(type: .system)
    private let globeButton = UIButton(type: .system)
    private let header = UIStackView()
    private let stickerPanel = UIView()
    private let abcButton = UIButton(type: .system)
    private let stickersButton = UIButton(type: .system)
    private let accessLabel = UILabel()
    private var isTyping = false
    private var isPresented = false
    // This opt-in personal build omits the typing switch. The store build always offers both modes.
    #if STICKERIZE_PICKER_ONLY && DEBUG
    private var pickerOnly: Bool { true }
    #else
    private var pickerOnly: Bool { false }
    #endif
    private let body = UIView()
    private var typingView: TypingKeysView?
    private let scopeButton = FolderScopeButton()
    private let matchButton = UIButton(type: .system)
    private let scopeList = FolderScopeList()
    private var toastHideWork: DispatchWorkItem?
    private var copiedID: UUID?
    private static let accent = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.95, green: 0.3, blue: 0.52, alpha: 1)
                                           : UIColor(red: 0.8, green: 0.12, blue: 0.38, alpha: 1)
    }
    private var heightConstraint: NSLayoutConstraint?

    override func loadView() {
        // A custom UIInputView so the system plays key clicks (when the user has them turned on).
        let view = ClickingInputView(frame: .zero, inputViewStyle: .keyboard)
        view.allowsSelfSizing = true
        // Clear, so hosts using the iOS 26+ glass keyboard background show through.
        view.backgroundColor = .clear
        self.view = view
        self.inputView = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        thumbnails.totalCostLimit = 20 * 1024 * 1024
        setUpViews()
        observer = store.observeChanges { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isPresented, !self.isTyping else { return }
                self.reload()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isPresented = true
        // Full Access and the shared suggestions preference can change between appearances.
        reload()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        guard isPresented else { return }
        if isTyping {
            typingView?.returnKeyTitle = Self.returnTitle(for: textDocumentProxy.returnKeyType)
        } else {
            showStickers()
        }
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        guard isPresented, !isTyping else { return }
        showStickers()
    }

    override func viewWillLayoutSubviews() {
        // On Face ID iPhones the system draws its own globe key below the keyboard; elsewhere we must offer one.
        globeButton.isHidden = !needsInputModeSwitchKey
        header.isHidden = pickerOnly && library.isEmpty && !needsInputModeSwitchKey
        heightConstraint?.constant = preferredHeight
        super.viewWillLayoutSubviews()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isPresented = false
        typingView?.stopDeleting()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // A fresh invocation starts with stickers and never carries a filter or a held key to another app.
        dismissedWord = nil
        clearMatch()
        clearToast()
        isTyping = false
        typingView?.reset()
        setScopeListHidden(true)
        updateMode()
        thumbnails.removeAllObjects()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        thumbnails.removeAllObjects()
    }

    /// Taller than the system keyboard so a few rows of large stickers fit; shorter in iPhone landscape so the host
    /// keeps part of the screen. The screen's shape is checked too, in case the size class doesn't change on rotation.
    /// (Not the window's: a keyboard's window is only keyboard-sized, so it is always wider than tall.)
    private var preferredHeight: CGFloat {
        let screenSize = view.window?.windowScene?.screen.bounds.size ?? .zero
        let landscapePhone = traitCollection.userInterfaceIdiom == .phone && screenSize.width > screenSize.height
        if traitCollection.verticalSizeClass == .compact || landscapePhone { return 200 }
        return traitCollection.userInterfaceIdiom == .pad ? 380 : 320
    }

    // MARK: Keyboard modes

    private func setTyping(_ typing: Bool) {
        guard !pickerOnly, isTyping != typing else { return }
        // Opening the sticker picker never pays for building a full set of keys.
        if typing && typingView == nil {
            let keys = TypingKeysView()
            keys.onText = { [weak self] text in self?.textDocumentProxy.insertText(text) }
            keys.onDelete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
            keys.translatesAutoresizingMaskIntoConstraints = false
            body.addSubview(keys)
            pin(keys, to: body)
            typingView = keys
        }
        guard let typingView else { return }
        isTyping = typing
        clearToast()
        setScopeListHidden(true)
        typingView.reset()
        if typing {
            clearMatch()
            typingView.returnKeyTitle = Self.returnTitle(for: textDocumentProxy.returnKeyType)
        } else {
            reload()
        }
        updateMode()
        UIAccessibility.post(notification: .layoutChanged, argument: typing ? stickersButton : abcButton)
    }

    private func updateMode() {
        stickerPanel.isHidden = isTyping
        typingView?.isHidden = !isTyping
        abcButton.isHidden = isTyping || pickerOnly
        stickersButton.isHidden = !isTyping
        accessLabel.isHidden = !isTyping || hasFullAccess
        copyLock.isHidden = isTyping || hasFullAccess || library.stickers.isEmpty || !statusButton.isHidden
        scopeButton.isHidden = isTyping || library.isEmpty || !statusButton.isHidden
        matchButton.isHidden = isTyping || matchedWord == nil || !statusButton.isHidden
    }

    private static func returnTitle(for type: UIReturnKeyType?) -> String {
        switch type ?? .default {
        case .go: String(localized: "go")
        case .search, .google, .yahoo: String(localized: "search")
        case .send: String(localized: "send")
        case .done: String(localized: "done")
        case .next: String(localized: "next")
        case .join: String(localized: "join")
        case .continue: String(localized: "continue")
        case .route: String(localized: "route")
        case .emergencyCall: String(localized: "call")
        default: String(localized: "return")
        }
    }

    // MARK: Stickers

    private func reload() {
        // A plain read: without Full Access the App Group is read-only, and readers never write.
        library = (try? store.library()) ?? StickerLibrary()
        if let scope, library.folder(scope) == nil { self.scope = nil }
        if library.isEmpty { setScopeListHidden(true) }
        else if !scopeList.isHidden { scopeList.show(library, current: scope) }
        // Every cell again, not just when the stickers change: Full Access (cell opacity) or a name may have.
        showStickers(reloadingCells: true)
    }

    /// Fills the grid: the stickers matching the word just typed, if any, otherwise the folder shown.
    private func showStickers(reloadingCells: Bool = false) {
        // Never request document text while typing, when suggestions are disabled or for an empty library.
        // The transient context stays on this stack. It is never persisted, logged or sent to the host app.
        let canSuggest = isPresented && !isTyping && !library.stickers.isEmpty && StickerPreferences.suggestionsEnabled
        let context = canSuggest ? textDocumentProxy.documentContextBeforeInput : nil
        let word = StickerLibrary.typedWord(in: context)
        if word != dismissedWord { dismissedWord = nil }
        let previous = stickers.map(\.id)
        let match = word == dismissedWord ? nil : library.suggestions(forTextBefore: context, in: scope)
        stickers = match?.stickers ?? library.stickers(inTree: scope)
        if reloadingCells || stickers.map(\.id) != previous { collectionView.reloadData() }

        scopeButton.update(path: library.path(to: scope).map(\.name), isOpen: !scopeList.isHidden)
        if let match {
            matchedWord = word
            var configuration = matchButton.configuration
            configuration?.title = match.word
            matchButton.configuration = configuration
            matchButton.accessibilityLabel = String(localized: "Showing stickers matching \(match.word)")
            matchButton.accessibilityHint = scope == nil
                ? String(localized: "Shows all stickers again") : String(localized: "Shows this folder's stickers again")
        } else {
            clearMatch()
        }
        updateMode()
        messageLabel.text = store.location == .local
            ? String(localized: "Stickerize can't reach its shared library. Open the app for details.")
            : scope != nil && !library.stickers.isEmpty ? String(localized: "No stickers in this folder yet.")
            : String(localized: "No stickers yet. Open the Stickerize app to make some.")
        messageLabel.isHidden = !stickers.isEmpty
    }

    private func clearMatch() {
        matchedWord = nil
        matchButton.configuration?.title = nil
        matchButton.accessibilityLabel = nil
        matchButton.accessibilityHint = nil
    }

    private func pick(_ folder: UUID?) {
        scope = folder
        setScopeListHidden(true)
        showStickers()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    private func setScopeListHidden(_ hidden: Bool) {
        let changed = scopeList.isHidden != hidden
        if !hidden { scopeList.show(library, current: scope) }
        scopeList.isHidden = hidden
        // VoiceOver would otherwise still reach the stickers under the list.
        for covered in [collectionView, messageLabel] as [UIView] { covered.accessibilityElementsHidden = !hidden }
        scopeButton.update(path: library.path(to: scope).map(\.name), isOpen: !hidden)
        if changed && isPresented && !isTyping { UIAccessibility.post(notification: .layoutChanged, argument: hidden ? collectionView : scopeList) }
    }

    private func copy(_ sticker: Sticker) {
        guard hasFullAccess else {
            showToast(String(localized: "Allow Full Access in Settings"))
            return
        }
        guard let item = try? store.pasteboardItem(for: sticker) else {
            showToast(String(localized: "That sticker is gone."))
            reload()
            return
        }
        // The file's bytes only (PNG, or GIF for animated stickers): setting a UIImage would also publish a JPEG
        // without alpha or animation, and some apps prefer it.
        UIPasteboard.general.setItems([[item.type.identifier: item.data]], options: [.localOnly: true])
        UIDevice.current.playInputClick()
        showToast(String(localized: "✓ Copied · Hold to paste"), copied: sticker.id)
    }

    // MARK: Layout

    private func setUpViews() {
        guard let inputView else { return }

        collectionView.accessibilityIdentifier = "keyboard.grid"
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(StickerCell.self, forCellWithReuseIdentifier: StickerCell.reuseIdentifier)

        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.font = .preferredFont(forTextStyle: .subheadline)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .secondaryLabel

        copyLock.tintColor = .secondaryLabel
        copyLock.isAccessibilityElement = true
        copyLock.accessibilityIdentifier = "keyboard.copyLocked"
        copyLock.accessibilityLabel = String(localized: "Copying stickers needs Full Access")

        statusButton.accessibilityIdentifier = "keyboard.copyStatus"
        statusButton.accessibilityHint = String(localized: "Dismiss to show sticker filters")
        statusButton.setTitleColor(Self.accent, for: .normal)
        statusButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        statusButton.titleLabel?.adjustsFontSizeToFitWidth = true
        statusButton.titleLabel?.minimumScaleFactor = 0.7
        statusButton.isHidden = true
        statusButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        statusButton.addAction(UIAction { [weak self] _ in self?.clearToast() }, for: .primaryActionTriggered)

        var globe = UIButton.Configuration.filled()
        globe.image = UIImage(systemName: "globe")
        globe.baseForegroundColor = .label
        globe.baseBackgroundColor = .secondarySystemBackground
        globe.cornerStyle = .capsule
        globe.contentInsets = .zero
        globeButton.configuration = globe
        globeButton.accessibilityIdentifier = "keyboard.next"
        globeButton.accessibilityLabel = String(localized: "Next keyboard")
        globeButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globeButton.isHidden = true

        scopeButton.accessibilityIdentifier = "keyboard.scope"
        scopeButton.configuration?.baseForegroundColor = .label
        scopeButton.configuration?.background.backgroundColor = .secondarySystemBackground
        scopeButton.configuration?.cornerStyle = .capsule
        scopeButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            setScopeListHidden(!scopeList.isHidden)
        }, for: .primaryActionTriggered)
        var chip = UIButton.Configuration.tinted()
        chip.baseForegroundColor = Self.accent
        matchButton.accessibilityIdentifier = "keyboard.match"
        chip.image = UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1))
        chip.imagePlacement = .trailing
        chip.imagePadding = 4
        chip.cornerStyle = .capsule
        chip.titleLineBreakMode = .byTruncatingTail
        chip.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 8)
        // Capped so it fits the header at any text size.
        chip.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15), maximumPointSize: 22)
            return attributes
        }
        matchButton.configuration = chip
        matchButton.isHidden = true
        matchButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            dismissedWord = matchedWord
            showStickers()
        }, for: .primaryActionTriggered)
        if !pickerOnly {
            configureModeButton(abcButton, title: "ABC", identifier: "keyboard.abc", typing: true)
            configureModeButton(stickersButton, title: String(localized: "Stickers"), identifier: "keyboard.stickers", typing: false)
            accessLabel.text = String(localized: "Full Access off")
            accessLabel.textColor = .secondaryLabel
            accessLabel.font = .systemFont(ofSize: 14, weight: .medium)
            accessLabel.accessibilityIdentifier = "keyboard.accessOff"
        }

        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        scopeButton.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        matchButton.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        for item in [globeButton, stickersButton, scopeButton, matchButton, statusButton, spacer, copyLock, abcButton, accessLabel] {
            header.addArrangedSubview(item)
        }
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 5
        // Allow the personal picker's header to collapse when its library is empty.
        let headerHeight = header.heightAnchor.constraint(equalToConstant: 44)
        headerHeight.priority = .init(999)
        headerHeight.isActive = true
        let globeWidth = globeButton.widthAnchor.constraint(equalToConstant: 44)
        globeWidth.priority = .init(999)
        globeWidth.isActive = true
        // 32-point pills inside 44-point targets. Both builds reserve the same space.
        for button in [globeButton, scopeButton, matchButton, abcButton, stickersButton] {
            button.configuration?.background.backgroundInsets = .init(top: 6, leading: 0, bottom: 6, trailing: 0)
            button.heightAnchor.constraint(equalTo: header.heightAnchor).isActive = true
        }
        let minScopeWidth = scopeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 64)
        minScopeWidth.priority = .init(990)
        minScopeWidth.isActive = true

        scopeList.isHidden = true
        scopeList.backgroundColor = .systemBackground
        scopeList.onPick = { [weak self] folder in self?.pick(folder) }

        for subview in [collectionView, messageLabel, scopeList] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            stickerPanel.addSubview(subview)
        }

        // Two sibling panels keep the grid laid out at its original scroll position while typing.
        stickerPanel.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(stickerPanel)
        pin(stickerPanel, to: body)
        let column = UIStackView(arrangedSubviews: [header, body])
        column.axis = .vertical
        column.isLayoutMarginsRelativeArrangement = true
        column.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        column.translatesAutoresizingMaskIntoConstraints = false
        inputView.addSubview(column)
        updateMode()
        pin(collectionView, to: stickerPanel)
        pin(scopeList, to: stickerPanel)
        let height = inputView.heightAnchor.constraint(equalToConstant: 320)
        height.priority = .defaultHigh
        heightConstraint = height
        NSLayoutConstraint.activate([
            height,
            column.topAnchor.constraint(equalTo: inputView.topAnchor),
            column.leadingAnchor.constraint(equalTo: inputView.safeAreaLayoutGuide.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: inputView.safeAreaLayoutGuide.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: inputView.safeAreaLayoutGuide.bottomAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: stickerPanel.leadingAnchor, constant: 18),
            messageLabel.trailingAnchor.constraint(equalTo: stickerPanel.trailingAnchor, constant: -18),
        ])
    }

    private func pin(_ child: UIView, to parent: UIView) {
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
        ])
    }

    private func configureModeButton(_ button: UIButton, title: String, identifier: String, typing: Bool) {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseForegroundColor = Self.accent
        config.baseBackgroundColor = .secondarySystemBackground
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 0, leading: 12, bottom: 0, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 15, weight: .semibold)
            return attributes
        }
        if !typing {
            config.image = UIImage(systemName: "face.smiling")
            config.imagePadding = 6
        }
        button.configuration = config
        button.accessibilityIdentifier = identifier
        button.accessibilityHint = typing ? String(localized: "Show typing keys") : String(localized: "Show stickers")
        button.setContentCompressionResistancePriority(.init(998), for: .horizontal)
        button.addAction(UIAction { [weak self] _ in self?.setTyping(typing) }, for: .primaryActionTriggered)
    }

    /// Three columns on an iPhone in portrait (cells of about 130 pt); more on wider screens.
    private static func columnCount(forWidth width: CGFloat) -> Int {
        max(3, Int(width / 130))
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let columns = Self.columnCount(forWidth: environment.container.effectiveContentSize.width)
            let fraction = 1 / CGFloat(columns)
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(fraction),
                                                                heightDimension: .fractionalWidth(fraction)))
            // Preserve the original first row and inter-row gap with the larger header targets.
            item.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 4, bottom: 6, trailing: 4)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                             heightDimension: .fractionalWidth(fraction)),
                                                           repeatingSubitem: item, count: columns)
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0)
            return section
        }
    }

    private func clearToast() {
        toastHideWork?.cancel()
        toastHideWork = nil
        copiedID = nil
        statusButton.isHidden = true
        updateCopiedCells()
        updateMode()
    }

    private func updateCopiedCells() {
        for case let cell as StickerCell in collectionView.visibleCells {
            cell.displayCopied(copiedID != nil && cell.stickerID == copiedID, accent: Self.accent)
        }
    }

    private func showToast(_ text: String, copied: UUID? = nil) {
        toastHideWork?.cancel()
        copiedID = copied
        updateCopiedCells()
        statusButton.setTitle(text, for: .normal)
        statusButton.isHidden = false
        updateMode()
        UIAccessibility.post(notification: .announcement, argument: text)
        let work = DispatchWorkItem { [weak self] in self?.clearToast() }
        toastHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func thumbnail(for sticker: Sticker, pixelSize: Int, completion: @escaping @MainActor (UIImage?) -> Void) {
        let key = sticker.id as NSUUID
        if let cached = thumbnails.object(forKey: key) { return completion(cached) }
        let url = store.fileURL(for: sticker)
        Task.detached(priority: .userInitiated) {
            let image = ImageLoader.thumbnail(contentsOf: url, maxPixelSize: pixelSize).map { UIImage(cgImage: $0) }
            await MainActor.run { [weak self] in
                if let image, let cgImage = image.cgImage {
                    self?.thumbnails.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
                }
                completion(image)
            }
        }
    }
}

extension KeyboardViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        stickers.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: StickerCell.reuseIdentifier, for: indexPath) as! StickerCell
        let sticker = stickers[indexPath.item]
        cell.stickerID = sticker.id
        cell.accessibilityIdentifier = "keyboard.sticker.\(indexPath.item)"
        cell.displayCopied(copiedID == sticker.id, accent: Self.accent)
        cell.imageView.image = nil
        cell.badge.isHidden = !sticker.isAnimated
        cell.accessibilityLabel = sticker.isAnimated ? String(localized: "\(sticker.name), animated") : sticker.name
        cell.accessibilityHint = hasFullAccess ? String(localized: "Copies the sticker so you can paste it")
            : String(localized: "Copying requires Full Access. You can still browse stickers.")
        cell.contentView.alpha = hasFullAccess ? 1 : 0.78
        // Decode at the cell's real size (stickers are at most 618 px, so this never upscales).
        let side = collectionView.bounds.width / CGFloat(Self.columnCount(forWidth: collectionView.bounds.width))
        let pixels = max(64, Int(side * traitCollection.displayScale))
        thumbnail(for: sticker, pixelSize: pixels) { [weak cell] image in
            guard let cell, cell.stickerID == sticker.id else { return }
            cell.imageView.image = image
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard stickers.indices.contains(indexPath.item) else { return }
        copy(stickers[indexPath.item])
    }
}

/// Enables UIDevice.playInputClick() for this keyboard.
private final class ClickingInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

private final class StickerCell: UICollectionViewCell {
    static let reuseIdentifier = "StickerCell"
    let imageView = UIImageView()
    /// "GIF" on animated stickers (the grid shows their first frame, to keep the keyboard's memory low).
    let badge = UILabel()
    var stickerID: UUID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        imageView.frame = contentView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(imageView)
        badge.text = "GIF"
        badge.font = .systemFont(ofSize: 10, weight: .bold)
        badge.textColor = .label
        badge.backgroundColor = .secondarySystemBackground
        badge.textAlignment = .center
        badge.layer.cornerRadius = 4
        badge.layer.masksToBounds = true
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            badge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            badge.widthAnchor.constraint(equalToConstant: 28),
            badge.heightAnchor.constraint(equalToConstant: 16),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        contentView.layer.cornerRadius = 19
    }

    func displayCopied(_ copied: Bool, accent: UIColor) {
        contentView.layer.borderColor = accent.cgColor
        contentView.layer.borderWidth = copied ? 1.5 : 0
        accessibilityValue = copied ? String(localized: "Copied") : nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { imageView.alpha = isHighlighted ? 0.5 : 1 }
    }
}
