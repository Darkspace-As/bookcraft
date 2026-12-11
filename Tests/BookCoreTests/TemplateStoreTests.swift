import Foundation
import XCTest
@testable import BookCore

final class TemplateStoreTests: XCTestCase {
    private func sandbox() throws -> URL { let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true);try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true);return url }
    func testVersionDefaultAndCopy() throws {
        let dir=try sandbox();defer{try? FileManager.default.removeItem(at:dir)};let s=TemplateStore(root:dir)
        let v1=try s.save(name:"私人模板",kind:.complete,recipe:TemplateEngine.preset(.classic));try s.setDefault(v1.id)
        let v2=try s.save(name:"新版",kind:.complete,recipe:TemplateEngine.preset(.modern),id:v1.id)
        XCTAssertEqual(v2.revision,2);XCTAssertEqual(try s.load().latest.count,1);XCTAssertEqual(try s.load().revisions.count,2);XCTAssertEqual(try s.load().defaultID,v1.id)
        XCTAssertEqual(v1.recipe.design?.frontPages?.first?.theme,.classic)
        let copy=try s.duplicate(v1,name:"副本");XCTAssertNotEqual(copy.id,v1.id);XCTAssertEqual(copy.revision,1)
        try s.delete(v1.id);XCTAssertNil(try s.load().defaultID);XCTAssertEqual(try s.load().latest.count,1)
    }
    func testCompositionAndArchive() throws {
        let dir=try sandbox();defer{try? FileManager.default.removeItem(at:dir)};let s=TemplateStore(root:dir)
        let a=try s.save(name:"扉页",kind:.frontPages,recipe:TemplateEngine.preset(.paper)),b=try s.save(name:"正文",kind:.typography,recipe:TemplateEngine.preset(.modern))
        XCTAssertNil(a.recipe.design?.typography);XCTAssertNil(b.recipe.design?.frontPages);XCTAssertThrowsError(try s.setDefault(a.id));XCTAssertThrowsError(try TemplateEngine.compose(TemplateRecipe(),components:[a,a]))
        let r=try TemplateEngine.compose(TemplateRecipe(),components:[a,b]);let t=try s.save(name:"组合",kind:.complete,recipe:r)
        let imported=try s.importArchive(s.export(t));XCTAssertNotEqual(imported.id,t.id);XCTAssertEqual(imported.recipe.design?.frontPages?.first?.theme,.paper);XCTAssertEqual(imported.recipe.design?.typography?.background,"#263237")
        _=try s.save(name:"变更",kind:.frontPages,recipe:TemplateEngine.preset(.minimal),id:a.id);XCTAssertEqual(try s.load().latest.first{$0.id==t.id}?.recipe.design?.frontPages?.first?.theme,.paper)
        XCTAssertThrowsError(try s.importArchive(Data("{\"schemaVersion\":9}".utf8)))
    }
    func testApplyVariablesAndExport() throws {
        let dir=try sandbox();defer{try? FileManager.default.removeItem(at:dir)};let projects=ProjectStore(root:dir.appendingPathComponent("projects")),templates=TemplateStore(root:dir.appendingPathComponent("templates"));let source=dir.appendingPathComponent("原书.txt"),raw=Data("第一章\n原文 & <内容>  ".utf8);try raw.write(to:source)
        var draft=try projects.importFile(source);draft.title="书名 & {{author}}";draft.author="甲";draft=try projects.save(draft)
        var r=TemplateEngine.preset(.classic),plan=TextPlan();plan.trimTrailingWhitespace=true;r.plan=plan;r.design?.frontPages?[0].imprint="{{author}} · {{wordCount}} · {{edition}}";var info=InfoPage();info.edition="初版";r.design?.infoPage=info
        let t=try templates.save(name:"全书",kind:.complete,recipe:r),a=try TemplateEngine.prepare(t,for:draft,store:projects)
        XCTAssertTrue(a.report?.requiresConfirmation==true);XCTAssertNil(try projects.read(draft.id).design);XCTAssertEqual(a.draft.design?.frontPages?.first?.subtitle,"书名 & {{author}}")
        let saved=try projects.save(a.draft);XCTAssertEqual(try projects.read(saved.id).templateID,t.id);XCTAssertEqual(saved.preferredOutput,.epub);let output=try projects.export(saved,format:.epub),book=try BookEngine.load(output);XCTAssertTrue(book.chapters.first?.text.contains("书名 & {{author}}") == true);XCTAssertEqual(try Data(contentsOf:source),raw)
    }
    func testValidationAndStandaloneEPUBCleanupRestrictions() throws {
        let dir=try sandbox();defer{try? FileManager.default.removeItem(at:dir)};let p=ProjectStore(root:dir.appendingPathComponent("projects")),s=TemplateStore(root:dir.appendingPathComponent("templates"));var r=TemplateEngine.preset(.classic);r.design?.typography?.lineHeight=9;XCTAssertThrowsError(try s.save(name:"坏配置",kind:.complete,recipe:r));XCTAssertThrowsError(try s.save(name:" ",kind:.complete,recipe:TemplateRecipe()))
        let source=dir.appendingPathComponent("book.epub"),b=try BookEngine.parse(Data("正文".utf8),format:.txt);try BookEngine.export(b,as:.epub).write(to:source);let d=try p.importFile(source);r=TemplateRecipe();r.plan=TextPlan();let t=try s.save(name:"清洗",kind:.cleanup,recipe:r);XCTAssertThrowsError(try TemplateEngine.prepare(t,for:d,store:p));XCTAssertNil(try p.read(d.id).plan)
    }
    func testSelectiveTypographyOverlayAndLegacyReplacement()throws {
        let dir=try sandbox();defer{try? FileManager.default.removeItem(at:dir)};let store=TemplateStore(root:dir)
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt);var template=Template();template.indent=3;template.lineHeight=2
        let extracted=try StyleExtraction.extract(BookEngine.parse(BookEngine.export(book,as:.epub,template:template),format:.epub))
        let part=try StyleExtraction.select(extracted,fields:["p.text-indent"]);XCTAssertThrowsError(try StyleExtraction.select(extracted,fields:[]));XCTAssertThrowsError(try StyleExtraction.select(extracted,fields:["unknown"]))
        let saved=try store.save(name:"局部缩进",kind:.typography,recipe:part),imported=try store.importArchive(store.export(saved));XCTAssertEqual(imported.recipe.overlayTypography,true)
        var base=TemplateEngine.preset(.modern);base.design?.typography?.font = .sansSerif;base.design?.typography?.notes = .subtle
        let result=try TemplateEngine.compose(base,components:[imported]);XCTAssertEqual(result.design?.typography?.indent,3);XCTAssertEqual(result.design?.typography?.lineHeight,1.8);XCTAssertEqual(result.design?.typography?.background,"#263237");XCTAssertEqual(result.design?.typography?.font,.sansSerif);XCTAssertEqual(result.design?.typography?.notes,.subtle);XCTAssertEqual(result.design?.frontPages?.first?.theme,.modern)
        var legacy=part;legacy.overlayTypography=nil;let replaced=TemplateEngine.merge(base,legacy,kind:.typography);XCTAssertNil(replaced.design?.typography?.background);XCTAssertNil(replaced.design?.typography?.font)
        // Explicit family selection clears prior embedded bytes; unrelated fields do not.
        base.design?.fontData=Data([1,2,3]);base.design?.fontEmbeddingAuthorized=true;base.design?.typography?.font = .embedded
        XCTAssertEqual(TemplateEngine.merge(base,part,kind:.typography).design?.fontData,Data([1,2,3]))
        var chosen=part;chosen.design?.typography?.font = .serif;let family=TemplateEngine.merge(base,chosen,kind:.typography);XCTAssertNil(family.design?.fontData);XCTAssertNil(family.design?.fontEmbeddingAuthorized)
    }

    func testSealTemplateArchiveAndOnePassVariables()throws {
        let dir=try sandbox();defer{try? FileManager.default.removeItem(at:dir)}
        let templates=TemplateStore(root:dir.appendingPathComponent("templates")),projects=ProjectStore(root:dir.appendingPathComponent("projects")),url=dir.appendingPathComponent("original.txt")
        try Data("正文".utf8).write(to:url);var draft=try projects.importFile(url);draft.title="山海 {{author}}";draft.author="作者"
        var recipe=TemplateEngine.preset(.classic);recipe.design?.frontPages?[0].sealText="{{title}} & {{author}}";recipe.design?.frontPages?[0].background="#F6EFE1"
        let t=try templates.save(name:"印章",kind:.frontPages,recipe:recipe),copy=try templates.importArchive(templates.export(t))
        let applied=try TemplateEngine.prepare(copy,for:draft,store:projects)
        XCTAssertEqual(applied.draft.design?.frontPages?.first?.sealText,"山海 {{author}} & 作者");XCTAssertEqual(applied.draft.design?.frontPages?.first?.background,"#F6EFE1")
        let out=try BookEngine.parse(BookEngine.export(projects.book(applied.draft),as:.epub,design:applied.draft.design),format:.epub)
        XCTAssertTrue(out.chapters.first?.text.contains("山海 {{author}} & 作者")==true)
    }

}
