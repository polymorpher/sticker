import XCTest

/// Opt in with a disposable simulator, BUNDLE_ID_PREFIX=xyz.hiddenstate.stickerize.qa and the
/// Stickerize keyboard enabled first. These cases never clear the library of a normal installation.
@MainActor
final class ReleaseFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator fixtures only")
        #else
        guard Bundle(for: Self.self).bundleIdentifier == "xyz.hiddenstate.stickerize.qa.UITests" else {
            throw XCTSkip("Use the dedicated .qa bundle prefix on a disposable simulator")
        }
        continueAfterFailure = false
        #endif
    }

    private func start(_ args: String...) {
        app = XCUIApplication()
        app.launchArguments = args
        app.launch()
    }

    private func capture(_ name: String) {
        let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    private func find(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func press(_ id: String) {
        let element = find(id)
        XCTAssertTrue(element.waitForExistence(timeout: 6), "Missing \(id)")
        element.tap()
    }

    @discardableResult
    private func openStickerKeyboard() -> XCUIElement {
        start("-StickerizeDebugScreen", "keyboard")
        let field = app.textViews["qa.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let lock = find("keyboard.copyLocked")
        if !lock.waitForExistence(timeout: 5) {
            if !app.keyboards.firstMatch.exists { field.tap() }
            // A reinstall can leave the system keyboard active even with Stickerize first.
            let globe = app.buttons.matching(NSPredicate(
                format: "label == %@ AND value == %@", "Next keyboard", "Stickerize"
            )).firstMatch
            if globe.waitForExistence(timeout: 3) { globe.tap() }
            XCTAssertTrue(lock.waitForExistence(timeout: 10),
                          "Select the Stickerize QA keyboard with Full Access off")
        }
        return field
    }

    func testPrivacyAndPreferences() throws {
        start("-StickerizeDebugScreen", "setup")
        let toggle = app.switches["setup.suggestions"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        func waitForValue(_ value: String) {
            let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                    object: toggle)
            wait(for: [updated], timeout: 5)
        }
        let old = try XCTUnwrap(toggle.value as? String)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let expected = old == "1" ? "0" : "1"
        waitForValue(expected)
        app.terminate()
        start("-StickerizeDebugScreen", "setup")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, expected)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        waitForValue(old)
        press("setup.privacy")
        let body = find("document.body")
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertTrue(body.label.contains("Stickerize privacy policy"))
        capture("Privacy policy")
    }

    /// The fixture comes from move-library.py --export-zip. Its only assets are a synthetic PNG and a GIF.
    func testCollectionTransfer() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let zip = root.appendingPathComponent("samples/legacy-collection.zip").path
        let sticker = "library.sticker.00000000-0000-4000-8000-00000000000A"
        let folder = "library.folder.00000000-0000-4000-8000-00000000000C"
        start("-StickerizeDebugReset", "YES", "-StickerizeDebugImport", zip)
        XCTAssertTrue(find("collection.confirm").waitForExistence(timeout: 10))
        capture("Preview the collection")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(find("collection.confirm").waitForNonExistence(timeout: 4))
        XCTAssertFalse(find(sticker).exists)
        app.terminate()

        start("-StickerizeDebugImport", zip)
        press("collection.confirm")
        XCTAssertTrue(app.staticTexts["Collection Imported"].waitForExistence(timeout: 6))
        press("collection.done")
        XCTAssertTrue(find(sticker).waitForExistence(timeout: 5))
        XCTAssertTrue(find(folder).exists)
        app.terminate()

        start("-StickerizeDebugImport", zip)
        press("collection.confirm")
        XCTAssertTrue(app.staticTexts["Nothing New to Import"].waitForExistence(timeout: 6))
        capture("Unchanged on repeat import")
        press("collection.done")
        XCTAssertTrue(find(sticker).waitForExistence(timeout: 5))
        press("library.add")
        press("collection.export")
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Stickerize-'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        capture("Share the ZIP")
    }

    func testWholeImageBatch() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let sources = ["test.jpg", "test2.jpg", "test3.jpg"].map { root.appendingPathComponent("samples/" + $0).path }
        start("-StickerizeDebugReset", "YES", "-StickerizeDebugImport", sources.joined(separator: "|"))
        press("batch.saveAll")
        XCTAssertTrue(find("batch.done").waitForExistence(timeout: 20))
        capture("Completed import")
        press("batch.done")
        let items = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'library.sticker.'"))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(items.count, 3)

        app.terminate()
        openStickerKeyboard()
        XCTAssertTrue(find("keyboard.sticker.2").waitForExistence(timeout: 10))
        #if STICKERIZE_PICKER_ONLY && DEBUG
        XCTAssertFalse(find("keyboard.abc").exists)
        #else
        XCTAssertTrue(find("keyboard.abc").exists)
        #endif
        XCTAssertFalse(find("keyboard.key.a").exists)
        let cells = (0...2).map { find("keyboard.sticker.\($0)").frame }
        XCTAssertEqual(cells[0].minY, cells[2].minY, accuracy: 1)
        XCTAssertLessThan(cells[0].midX, cells[1].midX)
        XCTAssertLessThan(cells[1].midX, cells[2].midX)
        press("keyboard.sticker.0")
        let message = find("keyboard.copyStatus")
        XCTAssertTrue(message.waitForExistence(timeout: 2))
        XCTAssertTrue(message.label.contains("Full Access"))
    }

    #if !STICKERIZE_PICKER_ONLY || !DEBUG
    func testTypingWithFullAccessOff() throws {
        let field = openStickerKeyboard()
        press("keyboard.abc")
        XCTAssertTrue(find("keyboard.accessOff").waitForExistence(timeout: 5))
        capture("ABC without Full Access")
        for key in ["key.a", "shift", "key.b", "123", "key.1", "symbols", "key.#", "delete", "letters", "space", "key.z"] {
            press("keyboard." + key)
        }
        XCTAssertEqual(field.value as? String, "aB1 z")
        press("keyboard.return")
        press("keyboard.key.c")
        XCTAssertEqual(field.value as? String, "aB1 z\nc")
        press("keyboard.stickers")
        XCTAssertTrue(find("keyboard.abc").waitForExistence(timeout: 5))
        XCTAssertFalse(find("keyboard.key.c").exists)
        capture("Return to stickers")
    }
    #endif
}
