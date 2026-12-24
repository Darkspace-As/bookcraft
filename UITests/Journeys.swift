import XCTest

final class Journeys: XCTestCase {
    @MainActor private func launch(_ style: String = "light", large: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","--test-"+style]
        if large { app.launchArguments.append("--test-large") }
        app.launch()
        return app
    }

    @MainActor private func tap(_ label: String, in app: XCUIApplication) {
        let item = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@ OR identifier == %@",label,label)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:12),label)
        for _ in 0..<4 where !item.isHittable { app.swipeUp() }
        item.tap()
    }

    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        sleep(1)
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }

    @MainActor func testSettings() {
        for (mode,large) in [("light",false),("dark",false),("light",true)] {
            let app = launch(mode,large:large)
            let key = large ? "large" : mode
            tap("设置",in:app)
            tap("关于书匠",in:app)
            XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '版本'")).firstMatch.waitForExistence(timeout:8))
            capture("about-"+key,app)
            app.navigationBars.buttons.firstMatch.tap()
            tap("权限与说明",in:app)
            XCTAssertFalse(app.switches.firstMatch.exists)
            capture("permissions-"+key,app)
            app.terminate()
        }
    }

    @MainActor func testScenes() {
        let app = launch()
        tap("模板",in:app)
        tap("内置精修方案",in:app)
        capture("scenes",app)
        let row = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '网文残留整理'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10))
        row.tap()
        capture("web-hints",app)
    }
}
