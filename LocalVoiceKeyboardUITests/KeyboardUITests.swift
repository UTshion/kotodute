import XCTest

@MainActor
final class KeyboardUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIApplication().terminate()
    }

    func testFourATaps() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        for _ in 0..<4 {
            button(in: app, "あ").tap()
            Thread.sleep(forTimeInterval: 0.7)
        }
        XCTAssertTrue(text(of: field).contains("ああああ"), text(of: field))
    }

    func testAKeyTypesHiragana() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "あ").tap()
        XCTAssertTrue(text(of: field).contains("あ"))
    }

    func testSpaceAndNewline() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "空白").tap()
        button(in: app, "改行").tap()
        let value = text(of: field)
        XCTAssertTrue(value.contains(" ") && value.contains("\n"), value)
    }

    func testDeleteRemovesCharacter() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "あ").tap()
        button(in: app, "削除").tap()
        XCTAssertFalse(text(of: field).contains("あ"))
    }

    func testHaDakutenCyclesToPaThenHa() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "は").tap()
        let mark = button(in: app, "゛゜")
        mark.tap()
        mark.tap()
        XCTAssertTrue(text(of: field).contains("ぱ"), text(of: field))
        mark.tap()
        XCTAssertTrue(text(of: field).hasSuffix("は"), text(of: field))
    }

    func testDakutenTurnsKaIntoGa() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "か").tap()
        button(in: app, "゛゜").tap()
        XCTAssertTrue(text(of: field).contains("が"))
    }

    func testNumberModeTypesDigits() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "ABC").tap()
        button(in: app, "123").tap()
        for digit in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"] {
            button(in: app, digit).tap()
        }
        XCTAssertTrue(text(of: field).contains("1234567890"), text(of: field))
    }

    func testFlickLeftInsertsKi() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        let ka = button(in: app, "か")
        let start = ka.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -48, dy: 0)))
        XCTAssertTrue(text(of: field).contains("き"), text(of: field))
    }

    func testCancelDoesNotInsert() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        let status = app.staticTexts["keyboardStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        button(in: app, "録音").tap()
        let started = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "録音中", "停止")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: started, evaluatedWith: status)], timeout: 20),
            .completed,
            status.exists ? status.label : "キーボードが消えた"
        )
        XCTAssertTrue(status.label.contains("録音中"), status.label)
        button(in: app, "取り消し").tap()
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "取り消しました"), evaluatedWith: status)], timeout: 10),
            .completed
        )
        XCTAssertFalse(text(of: field).contains("あ"))
    }

    func testSafariAddressBarReceivesHiragana() {
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        let names = ["アドレス", "検索またはアドレスを入力", "Address", "TabBarItemTitle", "URL"]
        var opened = false
        for name in names {
            let field = safari.textFields[name]
            if field.waitForExistence(timeout: 2) {
                field.tap()
                opened = true
                break
            }
            let button = safari.buttons[name]
            if button.waitForExistence(timeout: 1) {
                button.tap()
                opened = true
                break
            }
        }
        XCTAssertTrue(opened, safariHint(safari))
        for _ in 0..<8 {
            if safari.buttons.matching(NSPredicate(format: "label == %@", "あ")).firstMatch.exists {
                break
            }
            let next = safari.buttons["次のキーボード"]
            if next.exists {
                next.tap()
            }
        }
        let key = safari.buttons.matching(NSPredicate(format: "label == %@", "あ")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5), safariHint(safari))
        key.tap()
        let typed = safari.textFields.allElementsBoundByIndex.contains { text(of: $0).contains("あ") }
            || safari.textViews.allElementsBoundByIndex.contains { text(of: $0).contains("あ") }
        XCTAssertTrue(typed)
    }

    func testSafariAddressBarReturnTitle() {
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        let names = ["アドレス", "検索またはアドレスを入力", "Address", "TabBarItemTitle", "URL"]
        var opened = false
        for name in names {
            let field = safari.textFields[name]
            if field.waitForExistence(timeout: 2) {
                field.tap()
                opened = true
                break
            }
            let button = safari.buttons[name]
            if button.waitForExistence(timeout: 1) {
                button.tap()
                opened = true
                break
            }
        }
        XCTAssertTrue(opened, safariHint(safari))
        for _ in 0..<8 {
            if safari.buttons.matching(NSPredicate(format: "label == %@", "あ")).firstMatch.exists {
                break
            }
            let next = safari.buttons["次のキーボード"]
            if next.exists { next.tap() }
        }
        XCTAssertTrue(
            safari.buttons.matching(NSPredicate(format: "label == %@", "あ")).firstMatch.waitForExistence(timeout: 5),
            safariHint(safari)
        )
        let titles = ["開く", "検索", "送信", "完了", "進む", "改行"]
        let found = titles.first { title in
            safari.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch.exists
        } ?? ""
        print("SAFARI_RETURN \(found)")
        XCTAssertTrue(found == "開く" || found == "検索", found)
    }

    func testDiagnosticsShowBatteryAndMemory() {
        let app = XCUIApplication()
        app.launch()
        let battery = app.staticTexts["diagnosticBattery"]
        let memory = app.staticTexts["diagnosticMemory"]
        XCTAssertTrue(battery.waitForExistence(timeout: 15))
        XCTAssertTrue(memory.waitForExistence(timeout: 5))
        XCTAssertTrue(battery.label.contains("%") || battery.label.contains("取れません"), battery.label)
        XCTAssertTrue(memory.label.contains("MB"), memory.label)
        print("DIAG \(battery.label) | \(memory.label)")
    }

    func testSafariVoiceInsertsJapanese() {
        let host = XCUIApplication()
        host.launch()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        let names = ["アドレス", "検索またはアドレスを入力", "Address", "TabBarItemTitle", "URL"]
        var opened = false
        for name in names {
            let field = safari.textFields[name]
            if field.waitForExistence(timeout: 2) {
                field.tap()
                opened = true
                break
            }
            let button = safari.buttons[name]
            if button.waitForExistence(timeout: 1) {
                button.tap()
                opened = true
                break
            }
        }
        XCTAssertTrue(opened, safariHint(safari))
        for _ in 0..<8 {
            if safari.buttons.matching(NSPredicate(format: "label == %@", "録音")).firstMatch.exists {
                break
            }
            let next = safari.buttons["次のキーボード"]
            if next.exists {
                next.tap()
            }
        }
        let record = safari.buttons.matching(NSPredicate(format: "label == %@", "録音")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 8), safariHint(safari))
        record.tap()
        let status = safari.staticTexts["keyboardStatus"]
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed,
            status.label
        )
        NSLog("RECORDING_CONFIRMED")
        Thread.sleep(forTimeInterval: 12)
        let stop = safari.buttons.matching(NSPredicate(format: "label == %@", "停止")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), status.label)
        stop.tap()
        let finished = NSPredicate(
            format: "(label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@) AND NOT (label CONTAINS %@)",
            "秒",
            "失敗",
            "空",
            "認識中"
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: finished, evaluatedWith: status)], timeout: 90),
            .completed,
            status.label
        )
        let heard = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@ OR value CONTAINS %@", "時", "朝", "明日")
        let inserted = safari.textFields.matching(heard).firstMatch.waitForExistence(timeout: 5)
            || safari.textViews.matching(heard).firstMatch.waitForExistence(timeout: 2)
        XCTAssertTrue(inserted, status.label)
    }

    func testNotesNewNoteReceivesHiragana() {
        let notes = XCUIApplication(bundleIdentifier: "com.apple.mobilenotes")
        notes.launch()
        let createNames = ["新規メモ", "New Note"]
        var created = false
        for name in createNames {
            let button = notes.buttons[name]
            if button.waitForExistence(timeout: 2) {
                button.tap()
                created = true
                break
            }
        }
        XCTAssertTrue(created, safariHint(notes))
        typeHiraganaA(in: notes)
        let typed = notes.textViews.allElementsBoundByIndex.contains { text(of: $0).contains("あ") }
        XCTAssertTrue(typed)
    }

    func testNotesVoiceInsertsJapanese() {
        let host = XCUIApplication()
        host.launch()
        let notes = XCUIApplication(bundleIdentifier: "com.apple.mobilenotes")
        notes.launch()
        let create = notes.buttons["新規メモ"]
        XCTAssertTrue(create.waitForExistence(timeout: 8), safariHint(notes))
        create.tap()
        let body = notes.textViews.firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.tap()
        let before = text(of: body)
        for _ in 0..<8 {
            if notes.buttons.matching(NSPredicate(format: "label == %@", "録音")).firstMatch.exists {
                break
            }
            let next = notes.buttons["次のキーボード"]
            if next.exists {
                next.tap()
            }
        }
        let record = notes.buttons.matching(NSPredicate(format: "label == %@", "録音")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 8), safariHint(notes))
        record.tap()
        let status = notes.staticTexts["keyboardStatus"]
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        NSLog("RECORDING_CONFIRMED")
        Thread.sleep(forTimeInterval: 12)
        let stop = notes.buttons.matching(NSPredicate(format: "label == %@", "停止")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        let heard = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@ OR value CONTAINS %@", "時", "朝", "明日")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: heard, evaluatedWith: body)], timeout: 90),
            .completed
        )
        XCTAssertNotEqual(text(of: body), before)
    }

    func testMailComposeReceivesHiragana() {
        let mail = XCUIApplication(bundleIdentifier: "com.apple.mobilemail")
        mail.open(URL(string: "mailto:nobody@example.com")!)
        XCTAssertTrue(mail.wait(for: .runningForeground, timeout: 8))
        let ready = mail.buttons["送信"].waitForExistence(timeout: 6) || mail.buttons["Send"].waitForExistence(timeout: 2)
        XCTAssertTrue(ready, safariHint(mail))
        typeHiraganaA(in: mail)
        let typed = mail.textViews.allElementsBoundByIndex.contains { text(of: $0).contains("あ") }
            || mail.textFields.allElementsBoundByIndex.contains { text(of: $0).contains("あ") }
        XCTAssertTrue(typed)
    }

    private func typeHiraganaA(in app: XCUIApplication) {
        for _ in 0..<8 {
            if app.buttons.matching(NSPredicate(format: "label == %@", "あ")).firstMatch.exists {
                break
            }
            let next = app.buttons["次のキーボード"]
            if next.exists {
                next.tap()
            }
        }
        let key = app.buttons.matching(NSPredicate(format: "label == %@", "あ")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5), safariHint(app))
        key.tap()
    }

    func testModelDownloadFailureThenRetry() {
        let app = XCUIApplication()
        app.launchArguments = ["-CorruptModelVocab", "-FailModelDownload"]
        app.launch()
        let download = app.buttons["モデルを取得"]
        XCTAssertTrue(download.waitForExistence(timeout: 15))
        let enabled = NSPredicate(format: "enabled == true")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: download)], timeout: 30), .completed)
        download.tap()
        XCTAssertTrue(app.staticTexts["取得に失敗しました。再試行できます。"].waitForExistence(timeout: 15))

        app.terminate()
        app.launchArguments = []
        app.launch()
        let retry = app.buttons["モデルを取得"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: retry)], timeout: 30), .completed)
        retry.tap()
        let ready = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "モデルを確認しました")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 120))
    }

    func testRerecordAfterCancel() {
        let app = XCUIApplication()
        app.launch()
        editor(in: app).tap()
        let status = app.staticTexts["keyboardStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        button(in: app, "録音").tap()
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        button(in: app, "取り消し").tap()
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "取り消しました"), evaluatedWith: status)], timeout: 10),
            .completed
        )
        button(in: app, "録音").tap()
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        button(in: app, "停止").tap()
        let done = NSPredicate(
            format: "(label CONTAINS %@ OR label CONTAINS %@) AND NOT (label CONTAINS %@) AND NOT (label CONTAINS %@)",
            "秒",
            "失敗",
            "録音中",
            "認識中"
        )
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: done, evaluatedWith: status)], timeout: 90), .completed)
    }

    func testGuidanceAndPrivacyVisible() {
        let app = XCUIApplication()
        app.launch()
        let source = app.staticTexts["FluidInference/cohere-transcribe-2.0-nano-coreml"]
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        let privacy = app.descendants(matching: .any)["privacyNotice"]
        let fullAccess = app.descendants(matching: .any)["fullAccessHelp"]
        let setup = app.descendants(matching: .any)["keyboardSetup"]
        let clicks = app.descendants(matching: .any)["keyboardClickHelp"]
        for _ in 0..<8 where !privacy.exists || !fullAccess.exists || !setup.exists || !clicks.exists {
            app.swipeUp()
        }
        XCTAssertTrue(setup.waitForExistence(timeout: 3))
        XCTAssertTrue(fullAccess.waitForExistence(timeout: 3))
        XCTAssertTrue(clicks.waitForExistence(timeout: 3))
        XCTAssertTrue(privacy.waitForExistence(timeout: 3))
    }

    func testMailVoiceInsertsJapanese() {
        let host = XCUIApplication()
        host.launch()
        let mail = XCUIApplication(bundleIdentifier: "com.apple.mobilemail")
        mail.open(URL(string: "mailto:nobody@example.com")!)
        XCTAssertTrue(mail.wait(for: .runningForeground, timeout: 20))
        let body = mail.textViews.allElementsBoundByIndex.last { view in
            let label = view.label
            return !label.contains("宛先") && !label.contains("件名") && !label.contains("@")
        }
        XCTAssertNotNil(body, "本文の入力欄が無い")
        body?.tap()
        let record = mail.buttons.matching(NSPredicate(format: "label == %@", "録音")).firstMatch
        if !record.waitForExistence(timeout: 8) {
            let next = mail.buttons["次のキーボード"]
            if next.exists { next.tap() }
        }
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        record.tap()
        let status = mail.staticTexts["keyboardStatus"]
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 20),
            .completed
        )
        NSLog("RECORDING_CONFIRMED")
        Thread.sleep(forTimeInterval: 12)
        mail.buttons.matching(NSPredicate(format: "label == %@", "停止")).firstMatch.tap()
        let inserted = NSPredicate(format: "label CONTAINS %@ AND (label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@)", "挿入済み", "時", "朝", "明日")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: inserted, evaluatedWith: status)], timeout: 90),
            .completed,
            status.label
        )
    }

    func testDiscardMailDraft() {
        let mail = XCUIApplication(bundleIdentifier: "com.apple.mobilemail")
        mail.launch()
        let cancel = mail.buttons["キャンセル"]
        if cancel.waitForExistence(timeout: 4) {
            cancel.tap()
            let discard = mail.buttons["削除"]
            if discard.waitForExistence(timeout: 3) {
                discard.tap()
            }
        }
    }

    func testImmediateStopShowsResult() {
        let app = XCUIApplication()
        app.launch()
        editor(in: app).tap()
        let status = app.staticTexts["keyboardStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        button(in: app, "録音").tap()
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        button(in: app, "停止").tap()
        let done = NSPredicate(
            format: "(label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@) AND NOT (label CONTAINS %@)",
            "空",
            "失敗",
            "停止",
            "録音中"
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: done, evaluatedWith: status)], timeout: 90),
            .completed,
            status.label
        )
    }

    func testRecordingCapIsShown() {
        let app = XCUIApplication()
        app.launch()
        editor(in: app).tap()
        let status = app.staticTexts["keyboardStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        button(in: app, "録音").tap()
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        let capped = NSPredicate(format: "label CONTAINS %@", "90秒を超えた分は捨てました")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: capped, evaluatedWith: status)], timeout: 120),
            .completed,
            status.label
        )
        button(in: app, "取り消し").tap()
    }

    func testLongRecordingKeepsSpeechAfter35Seconds() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "録音").tap()
        let status = app.staticTexts["keyboardStatus"]
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        print("RECORDING_CONFIRMED")
        Thread.sleep(forTimeInterval: 55)
        button(in: app, "停止").tap()
        let heard = NSPredicate(
            format: "(value CONTAINS %@ OR value CONTAINS %@) AND value CONTAINS %@",
            "明日",
            "あす",
            "天気"
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: heard, evaluatedWith: field)], timeout: 120),
            .completed,
            text(of: field)
        )
    }

    func testSpokenSentenceInsertsText() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        button(in: app, "録音").tap()
        let status = app.staticTexts["keyboardStatus"]
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "録音中"), evaluatedWith: status)], timeout: 15),
            .completed
        )
        NSLog("RECORDING_CONFIRMED")
        Thread.sleep(forTimeInterval: 12)
        XCTAssertTrue(status.exists, "キーボードが消えた")
        XCTAssertTrue(status.label.contains("録音中"), status.label)
        let stop = app.buttons.matching(NSPredicate(format: "label == %@", "停止")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), status.label)
        stop.tap()
        let phase = app.staticTexts["keyboardPhase"]
        let deadline = Date().addingTimeInterval(90)
        var matched = false
        var lastPhase = ""
        while Date() < deadline {
            let token = phase.exists ? phase.label : "GONE"
            if token != lastPhase {
                NSLog("PHASE %@", token)
                lastPhase = token
            }
            let value = text(of: field)
            if value.contains("時") || value.contains("朝") || value.contains("明日") {
                matched = true
                break
            }
            Thread.sleep(forTimeInterval: 2)
        }
        if !matched {
            var trace = app.staticTexts["keyboardTrace"]
            for _ in 0..<4 where !trace.exists {
                app.swipeDown()
                trace = app.staticTexts["keyboardTrace"]
            }
            NSLog("TRACE %@", trace.exists ? trace.label : "missing")
        }
        XCTAssertTrue(matched, lastPhase)
    }

    func testKanaPunctuation() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "、").tap()
        let mark = button(in: app, "、")
        let start = mark.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -36, dy: 0)))
        let value = text(of: field)
        XCTAssertTrue(value.contains("、") && value.contains("。"), value)
    }

    func testShiftTypesCapital() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "ABC").tap()
        button(in: app, "大").tap()
        button(in: app, "Q").tap()
        button(in: app, "小").tap()
        button(in: app, "q").tap()
        let value = text(of: field)
        XCTAssertTrue(value.contains("Q") && value.contains("q"), value)
    }

    func testURLFieldShowsDotCom() {
        let app = XCUIApplication()
        app.launch()
        let field = app.textFields["urlField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        button(in: app, ".com").tap()
        XCTAssertTrue(text(of: field).contains(".com"), text(of: field))
    }

    func testSearchFieldShowsSearchKey() {
        let app = XCUIApplication()
        app.launch()
        let search = app.textFields["searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        _ = app.staticTexts["keyboardStatus"].waitForExistence(timeout: 15)
        let key = app.buttons.matching(NSPredicate(format: "label == %@", "検索")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 15), key.label)
    }

    func testKatakanaAandDakuten() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        let kana = app.buttons.matching(NSPredicate(format: "label == %@", "カナ")).firstMatch
        XCTAssertTrue(kana.waitForExistence(timeout: 10), app.buttons.allElementsBoundByIndex.prefix(24).map(\.label).joined(separator: "|"))
        kana.tap()
        button(in: app, "ア").tap()
        button(in: app, "カ").tap()
        button(in: app, "゛゜").tap()
        let value = text(of: field)
        XCTAssertTrue(value.contains("ア") && value.contains("ガ"), value)
    }

    func testSymbolModeTypesSlash() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "ABC").tap()
        button(in: app, "123").tap()
        button(in: app, "記号").tap()
        button(in: app, "/").tap()
        button(in: app, ":").tap()
        XCTAssertTrue(text(of: field).contains("/:"), text(of: field))
    }

    func testAsciiPeriod() {
        let app = XCUIApplication()
        app.launch()
        let field = editor(in: app)
        field.tap()
        button(in: app, "ABC").tap()
        button(in: app, "123").tap()
        button(in: app, ".").tap()
        XCTAssertTrue(text(of: field).contains("."))
    }

    private func editor(in app: XCUIApplication) -> XCUIElement {
        let field = app.textViews["dictationField"]
        if !field.waitForExistence(timeout: 8) {
            app.swipeUp()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.navigationBars.firstMatch.identifier)
        field.tap()
        let ours = app.buttons.matching(NSPredicate(format: "label == %@", "録音")).firstMatch
        for _ in 0..<8 where !ours.exists {
            let next = app.buttons["次のキーボード"]
            if next.waitForExistence(timeout: 2) {
                next.tap()
            }
        }
        XCTAssertTrue(ours.waitForExistence(timeout: 5), "音声入力キーボードが出ていない")
        return field
    }

    private func button(in app: XCUIApplication, _ label: String) -> XCUIElement {
        let key = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 10), label)
        return key
    }

    private func text(of field: XCUIElement) -> String {
        field.value as? String ?? ""
    }

    @MainActor
    private func safariHint(_ safari: XCUIApplication) -> String {
        var labels: [String] = []
        let elements = safari.textFields.allElementsBoundByIndex + safari.buttons.allElementsBoundByIndex
        for element in elements.prefix(24) {
            let label = element.label
            if label.count <= 16, !label.contains("."), !label.contains("/"), !label.contains("@") {
                labels.append(label)
            }
        }
        return labels.joined(separator: ",")
    }
}
