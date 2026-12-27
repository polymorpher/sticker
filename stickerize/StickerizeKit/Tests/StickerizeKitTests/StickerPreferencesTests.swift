import Foundation
@testable import StickerizeKit
import XCTest

final class StickerPreferencesTests: XCTestCase {
    func testOptOutSurvivesOpeningAnotherProcessAndRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let app = StickerPreferences.Setting(container: root)
        let keyboard = StickerPreferences.Setting(container: root)
        XCTAssertTrue(keyboard.isEnabled)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        try app.setEnabled(false)
        XCTAssertFalse(keyboard.isEnabled)
        XCTAssertFalse(StickerPreferences.Setting(container: root).isEnabled)
        try app.setEnabled(true)
        XCTAssertTrue(keyboard.isEnabled)
    }

    func testUnavailableOrCorruptSettingFailsClosed() throws {
        let missing = StickerPreferences.Setting(container: nil)
        XCTAssertFalse(missing.isEnabled)
        XCTAssertThrowsError(try missing.setEnabled(true))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let setting = StickerPreferences.Setting(container: root)
        try setting.setEnabled(false)
        let dir = root.appendingPathComponent("Library/Application Support")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        try Data([5, 7]).write(to: file)
        XCTAssertFalse(setting.isEnabled)
    }
}
