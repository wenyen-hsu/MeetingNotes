import XCTest

/// U-01〜U-05（第 9.9 節）。以 MEETINGNOTES_UITEST=1 啟動：暫存資料夾、獨立 Keychain service、Mock 傳輸。
final class MeetingNotesUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["MEETINGNOTES_UITEST"] = "1"
        app.launch()
    }

    override func tearDown() { app.terminate() }

    func openSettings() {
        #if os(macOS)
        app.typeKey(",", modifierFlags: .command)
        #else
        app.buttons["設定"].firstMatch.tap()
        _ = app.navigationBars["設定"].waitForExistence(timeout: 5)
        #endif
    }

    func press(_ e: XCUIElement) {
        #if os(macOS)
        e.click()
        #else
        e.tap()
        #endif
    }

    func scrollTo(_ e: XCUIElement) {
        #if os(iOS)
        var n = 0
        while !e.isHittable && n < 10 { app.swipeUp(); n += 1 }
        #endif
    }

    func test_U01_paidTierWarningOnTop() {
        openSettings()
        let warning = app.descendants(matching: .any)["paidTierWarning"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        let expected = "⚠️ 機密會議請使用付費層（Paid Tier）API Key。\n免費層（Free Tier）上傳的內容可能被 Google 用於改進產品，並可能由人工審閱。\n本 App 無法判斷你的 Key 屬於免費層或付費層，請自行確認你的 Google Cloud 專案已啟用計費。"
        XCTAssertEqual(warning.value as? String, expected)
    }

    /// 刻意拆開字面值，避免被當成真的 Key（D-05 掃描）
    let fakeKey = "AI" + "zaUITestOnly0000000000000000WXYZ"

    func test_U02_secureKeyFieldAndMask() {
        openSettings()
        let field = app.secureTextFields["apiKeyField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        press(field)
        field.typeText(fakeKey + "\r")
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "已儲存（結尾 WXYZ）", "已儲存（結尾 WXYZ）")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[fakeKey].exists)
    }

    func test_U03_vocabularyCounter() {
        openSettings()
        let counter = app.staticTexts["vocabularyCount"].firstMatch
        scrollTo(counter)
        XCTAssertTrue(counter.waitForExistence(timeout: 5))
        XCTAssertTrue(counter.label.contains("0 / 1000") || (counter.value as? String ?? "").contains("0 / 1000"), counter.debugDescription)
    }

    func test_U04_mockSmokeFlow() {
        let demo = app.buttons["建立示範會議（Debug／Mock）"].firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        press(demo)
        XCTAssertTrue(app.staticTexts["大家好，我們今天討論軟體上線的時程。"].waitForExistence(timeout: 20))
        #if os(macOS)
        app.radioButtons["會議摘要"].firstMatch.click()
        #else
        app.buttons["會議摘要"].firstMatch.tap()
        #endif
        XCTAssertTrue(app.staticTexts["示範會議：軟體上線"].waitForExistence(timeout: 5))
    }

    func test_U05_chunkFieldsDisabledWhenChunkingOff() {
        openSettings()
        let toggle = app.descendants(matching: .any)["enableChunking"].firstMatch
        scrollTo(toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let duration = app.descendants(matching: .any)["chunkDuration"].firstMatch
        scrollTo(duration)
        XCTAssertTrue(duration.isEnabled)
        #if os(iOS)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        #else
        toggle.click()
        #endif
        let predicate = NSPredicate(format: "isEnabled == false")
        expectation(for: predicate, evaluatedWith: duration)
        waitForExpectations(timeout: 5)
    }
}
