import XCTest
import UIKit

final class Journeys: XCTestCase {
    @MainActor private func launch(_ style: String = "light", large: Bool = false, environment:[String:String]=[:]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","--test-"+style]
        if environment["BOOKCRAFT_TEST_SITE"]=="fixture" {app.launchArguments.append("--test-qimao-page")}
        if large { app.launchArguments.append("--test-large") }
        app.launchEnvironment=environment
        app.launch()
        return app
    }

    @MainActor private func tap(_ label: String, in app: XCUIApplication) {
        let item = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@ OR identifier == %@",label,label)).firstMatch
        for attempt in 0..<6 {
            if item.waitForExistence(timeout:attempt==0 ? 8:3) {
                if item.isHittable && item.isEnabled {item.tap();return}
                if !item.isEnabled {sleep(1);continue}
                if item.frame.midY < app.frame.midY {app.swipeDown();continue}
            }
            app.swipeUp()
        }
        XCTFail("Missing control "+label)
    }

    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        // A document counter alone is visible before WebKit loads the XHTML.
        if name.hasPrefix("book-") || ["proof","config-proof","local-original","local-notes","local-applied","typography"].contains(name) {
            let content=app.webViews.staticTexts.firstMatch
            XCTAssertTrue(content.waitForExistence(timeout:35),"Empty rendered page: "+name)
        }
        sleep(2)
        let screen=XCUIScreen.main.screenshot()
        let item = XCTAttachment(screenshot:screen)
        item.name = name
        item.lifetime = .keepAlways
        add(item)
        if name.hasPrefix("book-backlink") || name.hasPrefix("book-footnote") {
            verifyVisibleChapter(screen,name)
        }
    }

    // The accessibility tree can already expose a link while WebKit tiles
    // are still black. Check the exact attachment from this light sample.
    @MainActor private func verifyVisibleChapter(_ screen:XCUIScreenshot,_ name:String) {
        guard let image=screen.image.cgImage else{return XCTFail("Missing screenshot")}
        let w=96,h=160
        var bytes=[UInt8](repeating:0,count:w*h)
        let ok=bytes.withUnsafeMutableBytes { pixels -> Bool in
            guard let ctx=CGContext(data:pixels.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                    space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return false}
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:CGFloat(w),height:CGFloat(h)))
            return true
        }
        XCTAssertTrue(ok)
        let middle=bytes[(w*h/5)..<(4*w*h/5)]
        let black=middle.filter{$0<16}.count,ink=middle.filter{$0<235}.count
        print("Chapter pixels \(name) black=\(black) ink=\(ink) of \(middle.count)")
        XCTAssertLessThan(black,middle.count/4,"Black chapter surface: "+name)
        XCTAssertGreaterThan(ink,middle.count/400,"Blank chapter surface: "+name)
    }

    @MainActor private func waitForCovers(_ ids:[String],in app:XCUIApplication) {
        for id in ids {
            let ready=app.descendants(matching:.any).matching(identifier:"edition-"+id).firstMatch
            XCTAssertTrue(ready.waitForExistence(timeout:55),"Cover not rendered: "+id)
        }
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

    @MainActor func testLocalBook(){
        let app=launch("illustrated-project")
        tap("应用模板",in:app)
        tap("用本书预览整书风格",in:app)
        XCTAssertTrue(app.navigationBars["整书风格库"].waitForExistence(timeout:25))
        app.swipeUp()
        waitForCovers(["large","paper","notes"],in:app)
        capture("gallery-more",app)
        tap("edition-notes",in:app)
        tap("原样",in:app)
        let read=app.descendants(matching:.any).matching(identifier:"read-proof").firstMatch
        XCTAssertTrue(read.waitForExistence(timeout:40))
        capture("local-original",app)
        tap("套用效果",in:app)
        XCTAssertTrue(read.waitForExistence(timeout:40))
        capture("local-notes",app)
        tap("确认应用到当前草稿",in:app)
        for title in ["整书风格库","应用模板"] {
            let bar=app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout:25))
            bar.buttons.firstMatch.tap()
        }
        let editor=app.navigationBars["电子书编辑"]
        XCTAssertTrue(editor.waitForExistence(timeout:30))
        let save=editor.buttons["保存"]
        XCTAssertTrue(save.waitForExistence(timeout:20))
        for _ in 0..<30 {
            if save.isEnabled {break}
            sleep(1)
        }
        XCTAssertTrue(save.isEnabled,"Template edits must survive returning to the book")
        capture("local-draft",app)
        tap("预览与导出",in:app)
        XCTAssertTrue(app.navigationBars["预览与导出"].waitForExistence(timeout:20))
        tap("查看排版效果",in:app)
        XCTAssertTrue(app.staticTexts["1 / 7"].waitForExistence(timeout:45))
        capture("local-applied",app)
        app.navigationBars["成品排版预览"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["预览与导出"].waitForExistence(timeout:20))
        tap("保存草稿并生成新文件",in:app)
        let share=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '分享或存储成品'")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout:45))
        capture("local-export",app)
    }

    @MainActor func testAutomaticBibliography() {
        let app=launch(environment:[
            "BOOKCRAFT_TEST_BOOK_URL":"https://www.qimao.com/shuku/1809361/",
            "BOOKCRAFT_TEST_SITE":"fixture"
        ])
        XCTAssertTrue(app.navigationBars["电子书编辑"].waitForExistence(timeout:45))
        tap("在线补全书目",in:app)
        tap("在七猫页面自动识别",in:app)
        let status=app.staticTexts["已识别七猫书目和封面。勾选封面后可预览替换效果。"]
        if !status.waitForExistence(timeout:25){app.swipeUp()}
        XCTAssertTrue(status.waitForExistence(timeout:15))
        if !status.isHittable {app.swipeUp()}
        capture("auto-metadata",app)
        tap("预览所选补全",in:app)
        let filename=app.staticTexts["逍遥四公子 — 修果.epub"]
        if !filename.waitForExistence(timeout:20){app.swipeUp()}
        XCTAssertTrue(filename.waitForExistence(timeout:20))
        if !filename.isHittable{app.swipeUp()}
        capture("auto-filename",app)
        #if OBSERVE_QIMAO
        // Separate opt-in field observation after all deterministic assertions.
        // No interaction with verification or login UI, and no website screenshots.
        app.terminate()
        observePublicPage()
        observeNetworkLookup(id:"1809361",stem:"逍遥四公子 — 修果",outside:false)
        observeNetworkLookup(id:"222767",stem:"离婚后她惊艳了世界 — 明婳",outside:true)
        #endif
    }

    #if OBSERVE_QIMAO
    @MainActor private func observeNetworkLookup(id:String,stem:String,outside:Bool){
        // Fresh process, real network, no injected header or response. Capture
        // the metadata screen only, before requesting any third-party artwork.
        let app=launch(environment:["BOOKCRAFT_TEST_BOOK_URL":"https://www.qimao.com/shuku/"+id+"/"])
        var state="no candidate with a cover"
        defer{
            let label=outside ? "QIMAO_OUTSIDE_OBSERVATION":"QIMAO_INDEX_OBSERVATION"
            let result=label+" "+id+": "+state
            print(result)
            let note=XCTAttachment(string:result)
            note.name="Automatic network lookup "+id
            note.lifetime = .keepAlways
            add(note)
            app.terminate()
        }
        XCTAssertTrue(app.navigationBars["电子书编辑"].waitForExistence(timeout:45))
        tap("在线补全书目",in:app)
        tap("查询书目",in:app)
        let preview=app.buttons["连同封面预览"]
        for _ in 0..<(outside ? 22:12) {
            if preview.waitForExistence(timeout:5){break}
            if app.navigationBars["七猫作品页"].exists {state="site verification still needed";return}
            if app.buttons["重试查询"].exists {state="lookup unavailable";return}
            if !app.buttons["取消"].exists {app.swipeUp()}
        }
        guard preview.exists else{return}
        if !preview.isHittable {app.swipeUp()}
        let indexed=app.staticTexts["qimao-index-result"].exists
        let direct=app.staticTexts["已识别七猫书目和封面。勾选封面后可预览替换效果。"].exists
        let archived=app.staticTexts["qimao-archive-result"].exists
        if outside {XCTAssertFalse(indexed)}
        XCTAssertTrue(indexed || direct || archived)
        let path=archived ? "archive":indexed ? "index":"official"
        state=path+" candidate, cover not verified"
        capture(outside ? "outside-live":"index-live",app)
        tap("连同封面预览",in:app)
        let filename=app.staticTexts[stem+".epub"]
        if !filename.waitForExistence(timeout:45){
            if app.buttons["保留现有封面，继续预览"].exists {state=path+" candidate, cover unavailable";return}
            app.swipeUp()
        }
        XCTAssertTrue(filename.waitForExistence(timeout:15))
        XCTAssertTrue(app.images["book-lookup-cover"].waitForExistence(timeout:10))
        tap("确认应用到当前草稿",in:app)
        tap("撤销本次补全",in:app)
        XCTAssertFalse(filename.exists)
        state=path+" candidate, cover, filename, apply and undo verified"
    }

    @MainActor private func observePublicPage(){
        let app=launch(environment:["BOOKCRAFT_TEST_BOOK_URL":"https://www.qimao.com/shuku/1809361/"])
        XCTAssertTrue(app.navigationBars["电子书编辑"].waitForExistence(timeout:45))
        tap("在线补全书目",in:app)
        tap("在七猫页面自动识别",in:app)
        let match=app.staticTexts["已识别七猫书目和封面。勾选封面后可预览替换效果。"]
        let textOnly=app.staticTexts["已识别七猫书目，本页未找到可核对的封面。"]
        let state:String
        if match.waitForExistence(timeout:40) || textOnly.exists {
            let hasCover=match.exists
            if !(hasCover ? match:textOnly).isHittable {app.swipeUp()}
            let title=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@", "逍遥四公子")).firstMatch
            state=title.exists ? (hasCover ? "title and cover URL":"title only"):"candidate not confirmed"
        }else if app.navigationBars["七猫作品页"].exists{
            state="site view open without verified metadata"
        }else{
            state="no verified result"
        }
        let result="QIMAO_LIVE_OBSERVATION 1809361: "+state
        print(result)
        let note=XCTAttachment(string:result)
        app.terminate()
        note.name="Public page observation"
        note.lifetime = .keepAlways
        add(note)
    }
    #endif

    @MainActor func testCopiedBibliography() {
        let app=launch(environment:[
            "BOOKCRAFT_TEST_BOOK_URL":"https://www.qimao.com/shuku/1809361/",
            "BOOKCRAFT_TEST_BOOK_HEADER":"逍遥四公子 9.3分\n完结 签约作品 历史 架空历史\n作者： 修果 主角： 宁宸\n635.11万字\n更新至 最新章节 2026-10-23 07:02:23"
        ])
        XCTAssertTrue(app.navigationBars["电子书编辑"].waitForExistence(timeout:45))
        tap("在线补全书目",in:app)
        XCTAssertTrue(app.navigationBars["在线补全书目"].waitForExistence(timeout:30))
        capture("lookup",app)
        tap("从七猫作品页复制书目",in:app)
        XCTAssertTrue(app.navigationBars["复制七猫书目"].waitForExistence(timeout:25))
        capture("lookup-copy",app)
        tap("识别并核对书目",in:app)
        XCTAssertTrue(app.navigationBars["在线补全书目"].waitForExistence(timeout:25))
        tap("选择未填写字段",in:app)
        capture("lookup-review",app)
        tap("预览所选补全",in:app)
        let filename=app.staticTexts["逍遥四公子 — 修果.epub"]
        if !filename.waitForExistence(timeout:20){app.swipeUp()}
        XCTAssertTrue(filename.waitForExistence(timeout:25))
        if !filename.isHittable{app.swipeUp()}
        capture("lookup-preview",app)
        tap("确认应用到当前草稿",in:app)
        tap("撤销本次补全",in:app)
        XCTAssertFalse(filename.exists)
    }

    @MainActor func testConfiguration(){
        let app=launch()
        tap("设置",in:app)
        tap("粘贴 AI 返回内容",in:app)
        tap("试用纸感模板示例",in:app)
        let proof=app.descendants(matching:.any).matching(NSPredicate(format:"label == '浏览套用后的成品'")).firstMatch
        for _ in 0..<5 {
            if proof.waitForExistence(timeout:5),proof.isHittable {break}
            app.swipeUp()
        }
        XCTAssertTrue(proof.isHittable)
        capture("checked-template",app)
        proof.tap()
        XCTAssertTrue(app.staticTexts["1 / 7"].waitForExistence(timeout:10))
        capture("config-proof",app)
    }

    @MainActor func testEdition() {
        let app=launch()
        tap("模板",in:app)
        tap("整书风格库",in:app)
        waitForCovers(["serial","song","modern","large"],in:app)
        capture("gallery",app)
        tap("edition-serial",in:app)
        let read=app.descendants(matching:.any).matching(identifier:"read-proof").firstMatch
        XCTAssertTrue(read.waitForExistence(timeout:45))
        capture("proof",app)
        tap("read-proof",in:app)
        for i in 0...6 {
            let indicator=app.staticTexts["\(i+1) / 7"]
            XCTAssertTrue(indicator.waitForExistence(timeout:10))
            if i==5 || i==6 {
                let label=i==5 ? "[1]":"返回正文"
                XCTAssertTrue(app.webViews.links.matching(NSPredicate(format:"label == %@",label)).firstMatch.waitForExistence(timeout:30))
            }
            capture("book-\(i)",app)
            if i<6 { tap("下一页",in:app) }
        }
        // A visited fragment also has a local jump link. Select the actual note and backlink.
        for (page,label,suffix) in [(6,"返回正文",""),(7,"[1]",""),(6,"返回正文","-again"),(7,"[1]","-again")] {
            let link=app.webViews.links.matching(NSPredicate(format:"label == %@",label)).firstMatch
            XCTAssertTrue(link.waitForExistence(timeout:25))
            if !link.isHittable {app.webViews.firstMatch.swipeUp()}
            link.tap()
            XCTAssertTrue(app.staticTexts["\(page) / 7"].waitForExistence(timeout:25))
            let target=page==6 ? "[1]":"返回正文"
            XCTAssertTrue(app.webViews.links.matching(NSPredicate(format:"label == %@",target)).firstMatch.waitForExistence(timeout:30))
            capture((page==6 ? "book-backlink":"book-footnote")+suffix,app)
        }
    }

    @MainActor func testTypography() {
        let app=launch()
        tap("设置",in:app)
        tap("排版增强",in:app)
        capture("typography",app)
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
