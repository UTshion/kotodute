import XCTest

/// Runs on the iPhone with the 音声入力 keyboard added and full access on.
/// Voice tests log `RECORDING_CONFIRMED`; the harness on the Mac then speaks
/// 「明日の朝は七時に起きます。」 near the phone.
@MainActor
final class KeyboardUITests: XCTestCase {
    /// The tests look keys and buttons up by their Japanese names, whatever the phone is set to.
    private static let inJapanese = ["-AppleLanguages", "(ja)"]

    override func setUp() {
        continueAfterFailure = false
        XCUIApplication().terminate()
    }

    // MARK: Typing

    func testKanaTapInsertsHiragana() {
        let (app, field) = launchWithKeyboard()
        key(app, "あ").tap()
        XCTAssertTrue(value(field).contains("あ"), value(field))
    }

    func testToggleInputCyclesAndAdvanceKeySeparates() {
        let (app, field) = launchWithKeyboard()
        let a = key(app, "あ")
        a.tap()
        a.tap()
        a.tap()
        XCTAssertTrue(value(field).hasSuffix("う"), value(field))
        key(app, "文字送り").tap()
        a.tap()
        XCTAssertTrue(value(field).hasSuffix("うあ"), value(field))
    }

    /// After a pause, tapping the same key starts a new character instead of cycling.
    func testSameKeyAfterPauseStartsNewCharacter() {
        let (app, field) = launchWithKeyboard()
        let na = key(app, "な")
        na.tap()
        Thread.sleep(forTimeInterval: 1.5)
        na.tap()
        XCTAssertTrue(value(field).hasSuffix("なな"), value(field))
    }

    func testUndoKeyStepsToggleBackwards() {
        let (app, field) = launchWithKeyboard()
        let ka = key(app, "か")
        ka.tap()
        ka.tap()
        XCTAssertTrue(value(field).hasSuffix("き"), value(field))
        key(app, "取り消す").tap()
        XCTAssertTrue(value(field).hasSuffix("か"), value(field))
    }

    func testFlickLeftInsertsKi() {
        let (app, field) = launchWithKeyboard()
        let ka = key(app, "か")
        let start = ka.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -48, dy: 0)))
        XCTAssertTrue(value(field).contains("き"), value(field))
    }

    /// A quick flick right after a tap on the same key adds a character instead of toggling
    /// the previous one (the flick's direction is read where the finger lifts).
    func testQuickFlickAfterTapOnSameKeyAddsCharacter() {
        let (app, field) = launchWithKeyboard()
        let ka = key(app, "か")
        ka.tap()
        let start = ka.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: -40, dy: 0)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(value(field).hasSuffix("かき"), value(field))
    }

    func testFlickUpOnPunctuationInsertsQuestionMark() {
        let (app, field) = launchWithKeyboard()
        let mark = key(app, "、")
        let start = mark.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -44)))
        XCTAssertTrue(value(field).contains("？"), value(field))
    }

    func testDakutenCyclesHaBaPa() {
        let (app, field) = launchWithKeyboard()
        key(app, "は").tap()
        let mark = key(app, "濁点")
        mark.tap()
        XCTAssertTrue(value(field).hasSuffix("ば"), value(field))
        mark.tap()
        XCTAssertTrue(value(field).hasSuffix("ぱ"), value(field))
        mark.tap()
        XCTAssertTrue(value(field).hasSuffix("は"), value(field))
    }

    func testDeleteRemovesComposingCharacter() {
        let (app, field) = launchWithKeyboard()
        key(app, "あ").tap()
        key(app, "削除").tap()
        XCTAssertFalse(value(field).contains("あ"), value(field))
    }

    func testReturnConfirmsThenInsertsNewline() {
        let (app, field) = launchWithKeyboard()
        key(app, "あ").tap()
        key(app, "確定").tap()
        key(app, "改行").tap()
        key(app, "空白").tap()
        let text = value(field)
        XCTAssertTrue(text.hasPrefix("あ\n") && text.hasSuffix(" "), text)
    }

    func testKatakanaCandidate() {
        let (app, field) = launchWithKeyboard()
        key(app, "あ").tap()
        key(app, "か").tap()
        let candidate = app.buttons["アカ"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        candidate.tap()
        XCTAssertTrue(value(field).contains("アカ"), value(field))
    }

    func testSpaceCyclesCandidatesWhileComposing() {
        let (app, field) = launchWithKeyboard()
        key(app, "あ").tap()
        // Like the system keyboard, the first 次候補 picks the best conversion and the next
        // press moves to the second.
        let first = app.buttons["candidate-0"]
        let second = app.buttons["candidate-1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        key(app, "次候補").tap()
        XCTAssertTrue(value(field).hasSuffix(first.label), value(field))
        key(app, "次候補").tap()
        let expected = second.label
        key(app, "確定").tap()
        XCTAssertTrue(value(field).hasSuffix(expected), value(field))
    }

    func testAlphabetModeToggleAndCase() {
        let (app, field) = launchWithKeyboard()
        key(app, "ABC").tap()
        let abc = key(app, "ABC")
        abc.tap()
        abc.tap()
        XCTAssertTrue(value(field).hasSuffix("b"), value(field))
        key(app, "大文字小文字").tap()
        XCTAssertTrue(value(field).hasSuffix("B"), value(field))
    }

    func testNumberModeTypesDigits() {
        let (app, field) = launchWithKeyboard()
        key(app, "ABC").tap()
        key(app, "☆123").tap()
        for digit in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"] {
            key(app, digit).tap()
        }
        XCTAssertTrue(value(field).contains("1234567890"), value(field))
        key(app, "あいう").tap()
        XCTAssertTrue(key(app, "あ").exists)
    }

    // MARK: Dictation

    func testCancelRecordingInsertsNothing() {
        let (app, field) = launchWithKeyboard()
        let before = value(field)
        startRecording(app)
        app.buttons["cancelRecording"].tap()
        XCTAssertTrue(app.buttons["stopRecording"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(value(field), before)
    }

    func testSpokenSentenceInsertsTextAndCanBeUndone() {
        let (app, field) = launchWithKeyboard(waitForModel: true)
        startRecording(app)
        NSLog("RECORDING_CONFIRMED")
        let recordingStarted = Date()
        let heard = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@ OR value CONTAINS %@ OR value CONTAINS %@", "時", "朝", "明日", "あす")
        // Auto-stop ends the recording after the sentence; fall back to the stop button.
        if XCTWaiter().wait(for: [expectation(for: heard, evaluatedWith: field)], timeout: 25) != .completed {
            let stop = app.buttons["stopRecording"]
            if stop.exists { stop.tap() }
            XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: heard, evaluatedWith: field)], timeout: 60), .completed,
                           app.staticTexts["keyboardStatus"].label)
        }
        NSLog("INSERTED_AFTER %.1f", Date().timeIntervalSince(recordingStarted))
        let undo = app.buttons["取り消す"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: NSCompoundPredicate(notPredicateWithSubpredicate: heard), evaluatedWith: field)], timeout: 5), .completed,
                       value(field))
    }

    func testNotesVoiceInsertsJapanese() {
        // The point of recognising in the keyboard's Audio Unit: the app is not running at all.
        XCUIApplication().terminate()
        let notes = XCUIApplication(bundleIdentifier: "com.apple.mobilenotes")
        notes.launch()
        let create = notes.buttons["新規メモ"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        create.tap()
        let body = notes.textViews.firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.tap()
        switchToOurKeyboard(notes)
        let before = value(body)
        startRecording(notes)
        NSLog("RECORDING_CONFIRMED")
        let heard = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@ OR value CONTAINS %@", "時", "朝", "明日")
        if XCTWaiter().wait(for: [expectation(for: heard, evaluatedWith: body)], timeout: 25) != .completed {
            let stop = notes.buttons["stopRecording"]
            if stop.exists { stop.tap() }
            XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: heard, evaluatedWith: body)], timeout: 60), .completed)
        }
        XCTAssertNotEqual(value(body), before)
    }

    // MARK: App

    func testDashboardAndSettingsShowGuidance() {
        let app = XCUIApplication()
        app.launchArguments += Self.inJapanese
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["serviceActivity"].waitForExistence(timeout: 10))
        app.tabBars.buttons["設定"].tap()
        for identifier in ["keyboardSetup", "fullAccessHelp", "keyboardClickHelp", "privacyNotice"] {
            let element = app.descendants(matching: .any)[identifier]
            for _ in 0..<6 where !element.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(element.exists, identifier)
        }
    }

    /// Saves screenshots of the keyboard and app screens for visual review.
    func testCaptureScreens() {
        let (app, _) = launchWithKeyboard()
        attachScreenshot("keyboard-kana")
        key(app, "あ").tap()
        key(app, "か").tap()
        attachScreenshot("keyboard-composing")
        let ka = key(app, "な")
        let center = ka.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.8)
        key(app, "確定").tap()
        key(app, "ABC").tap()
        attachScreenshot("keyboard-alphabet")
        key(app, "☆123").tap()
        attachScreenshot("keyboard-number")
        key(app, "あいう").tap()
        app.descendants(matching: .any)["voiceKey"].firstMatch.tap()
        _ = app.staticTexts["recordingTime"].waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 2)
        attachScreenshot("keyboard-recording")
        app.buttons["cancelRecording"].tap()
        app.swipeDown()
        app.tap()
        Thread.sleep(forTimeInterval: 1)
        app.swipeDown(velocity: .fast)
        attachScreenshot("dashboard-top")
        app.swipeUp()
        attachScreenshot("dashboard-middle")
        app.tabBars.buttons["設定"].tap()
        attachScreenshot("settings")
        app.tabBars.buttons["履歴"].tap()
        attachScreenshot("history")
    }

    /// Downloads the standard model from Settings and waits for verification.
    func testDownloadStandardModel() {
        let app = XCUIApplication()
        app.launchArguments += Self.inJapanese
        app.launch()
        app.tabBars.buttons["設定"].tap()
        let download = app.buttons["download-q8"]
        if download.waitForExistence(timeout: 10) {
            download.tap()
        }
        let verified = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "照合済み")).firstMatch
        XCTAssertTrue(verified.waitForExistence(timeout: 1200))
    }

    /// Prints the newest system log entries to the test console for diagnosis.
    func testDumpSystemLog() {
        let app = XCUIApplication()
        app.launchArguments += Self.inJapanese
        app.launch()
        app.tabBars.buttons["設定"].tap()
        let link = app.buttons["システムログ"]
        for _ in 0..<6 where !link.isHittable { app.swipeUp() }
        link.tap()
        Thread.sleep(forTimeInterval: 1.5)
        // Notices and errors only, so the interesting entries fit on screen.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "重要度")).firstMatch.tap()
        app.buttons["すべて"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        var texts: [String] = []
        for _ in 0..<10 {
            for label in app.collectionViews.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label)
            where !texts.contains(label) {
                texts.append(label)
            }
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        let attachment = XCTAttachment(string: texts.joined(separator: "\n"))
        attachment.name = "system-log"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: Helpers

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchWithKeyboard(waitForModel: Bool = false) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments += Self.inJapanese
        app.launch()
        if waitForModel {
            // The model must be on the device; the keyboard's extension loads it itself.
            let activity = app.descendants(matching: .any)["serviceActivity"]
            let ready = NSPredicate(format: "label CONTAINS %@", "使用可能")
            XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: ready, evaluatedWith: activity)], timeout: 90), .completed)
        }
        let field = app.textViews["dictationField"]
        for _ in 0..<4 where !field.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        switchToOurKeyboard(app)
        return (app, field)
    }

    private func switchToOurKeyboard(_ app: XCUIApplication) {
        let ours = app.descendants(matching: .any)["voiceKey"]
        // A plain globe tap only toggles between the two most recent keyboards, so pick ours
        // from the list that a long press opens.
        for _ in 0..<3 where !ours.waitForExistence(timeout: 3) {
            let globe = app.buttons["次のキーボード"]
            guard globe.waitForExistence(timeout: 3) else { continue }
            globe.press(forDuration: 1.5)
            let items = app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@ AND identifier != %@ AND elementType != %d",
                "音声入力", "dictation", XCUIElement.ElementType.application.rawValue))
            // The dashboard title has the same label; the keyboard list sits just above the globe.
            let lowerHalf = app.frame.height / 2
            _ = items.firstMatch.waitForExistence(timeout: 3)
            if let item = items.allElementsBoundByIndex.filter({ $0.exists && $0.frame.minY > lowerHalf })
                .max(by: { $0.frame.minY < $1.frame.minY }) {
                item.tap()
            } else {
                NSLog("SWITCH list item not found")
            }
        }
        XCTAssertTrue(ours.waitForExistence(timeout: 5), "音声入力キーボードが出ていない")
    }

    private func startRecording(_ app: XCUIApplication) {
        app.descendants(matching: .any)["voiceKey"].firstMatch.tap()
        let clock = app.staticTexts["recordingTime"]
        let running = NSPredicate(format: "label MATCHES %@", "^[0-9]+:[0-9]{2}$")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: running, evaluatedWith: clock)], timeout: 15), .completed,
                       app.staticTexts["keyboardStatus"].exists ? app.staticTexts["keyboardStatus"].label : "状態なし")
    }

    private func key(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), label)
        return element
    }

    private func value(_ field: XCUIElement) -> String {
        field.value as? String ?? ""
    }
}
