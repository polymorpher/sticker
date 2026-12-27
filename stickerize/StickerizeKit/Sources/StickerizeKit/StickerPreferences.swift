import Foundation

/// Shared with the keyboard, including when its group container is read-only.
/// This file contains a single boolean. Text from a conversation never enters it.
public enum StickerPreferences {
    private static var shared: Setting {
        let group = Bundle.main.object(forInfoDictionaryKey: StickerStore.appGroupInfoKey) as? String
        let container = group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        return Setting(container: container)
    }

    public static var suggestionsEnabled: Bool { shared.isEnabled }

    /// Only the containing app changes this setting. Re-read it when the keyboard appears.
    public static func setSuggestionsEnabled(_ enabled: Bool, notifying store: StickerStore) throws {
        try shared.setEnabled(enabled)
        StickerChangeObserver.post(name: store.changeNotificationName)
    }

    struct Setting {
        private let url: URL?

        init(container: URL?) {
            url = container?.appendingPathComponent("Library/Application Support/Stickerize-suggestions", isDirectory: false)
        }

        var isEnabled: Bool {
            guard let url else { return false }
            do {
                return try Data(contentsOf: url) == Data([1])
            } catch CocoaError.fileReadNoSuchFile {
                // Preserve existing local suggestions on upgrade. Fail closed on other read errors.
                return true
            } catch {
                return false
            }
        }

        func setEnabled(_ enabled: Bool) throws {
            guard let url else { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([enabled ? 1 : 0]).write(to: url, options: .atomic)
        }
    }
}
