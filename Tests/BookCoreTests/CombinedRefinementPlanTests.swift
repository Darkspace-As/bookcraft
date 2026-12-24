import Foundation
import XCTest
@testable import BookCore

final class CombinedRefinementPlanTests: XCTestCase {
    func testRoundTripAndSafeOptions() throws {
        let recipe = try RefinementRecipe(name: "整理", presets: [.trailingWhitespace])
        let template = TemplateRevision(id: UUID(), revision: 1, name: "纸白", kind: .complete,
                                        recipe: TemplateEngine.preset(.paper), created: Date())
        let plan = try CombinedRefinementPlan(name: "网文成品", refinement: recipe, template: template, preserveCover: true)
        let restored = try XCTUnwrap(CombinedRefinementCatalog.decode(CombinedRefinementCatalog.encode([plan])).first)
        XCTAssertEqual(restored.id, plan.id)
        XCTAssertEqual(try restored.resolve(in: [template])?.id, template.id)
        let options = try restored.options()
        XCTAssertEqual(options.output, .epub)
        XCTAssertEqual(options.refinement?.id, recipe.id)
        XCTAssertEqual(options.preserveBookCover, true)
        XCTAssertFalse(options.confirmChanges)
        XCTAssertFalse(options.confirmFont)
        XCTAssertFalse(options.allowLossy)
        XCTAssertNil(options.matchedCovers)
        let updated = TemplateRevision(id: template.id, revision: 2, name: template.name, kind: .complete,
                                       recipe: template.recipe, created: Date())
        XCTAssertThrowsError(try restored.resolve(in: [updated]))
        XCTAssertThrowsError(try restored.resolve(in: []))
        XCTAssertThrowsError(try CombinedRefinementCatalog.encode([plan, plan]))
    }

    func testNoTemplateAndInvalidName() throws {
        let recipe = try RefinementRecipe(name: "EPUB", presets: [.zeroWidthSpace])
        let plan = try CombinedRefinementPlan(name: "保留", refinement: recipe, template: nil, preserveCover: true)
        XCTAssertNil(try plan.resolve(in: []))
        XCTAssertThrowsError(try CombinedRefinementPlan(name: "", refinement: recipe, template: nil, preserveCover: true))
        let part = TemplateRevision(id: UUID(), revision: 1, name: "子模板", kind: .typography,
                                    recipe: TemplateRecipe(), created: Date())
        XCTAssertThrowsError(try CombinedRefinementPlan(name: "非法", refinement: recipe, template: part, preserveCover: true))
    }
}
