import Foundation
import XCTest
@testable import BookCore

final class CoverCanvasTests: XCTestCase {
    func testInitialMetadataAndLayerDuplication() throws {
        var canvas = CoverCanvas(title: "山海", author: "作者", usesPhoto: true)
        XCTAssertEqual(canvas.layers.map(\.text), ["山海", "作者"])
        XCTAssertTrue(canvas.usesPhoto)
        try canvas.validate()
        let copy = canvas.layers[0].duplicated()
        XCTAssertNotEqual(copy.id, canvas.layers[0].id)
        XCTAssertEqual(copy.text, canvas.layers[0].text)
        canvas.layers.append(copy)
        try canvas.validate()
        canvas.layers.append(copy)
        XCTAssertThrowsError(try canvas.validate())
    }

    func testTranslationAndResizeNeverEscapeCanvas() throws {
        var canvas = CoverCanvas(title: "书", author: "")
        for width in [0.15, 0.5, 1] {
            for height in [0.06, 0.4, 0.8] {
                canvas.layers[0].width = width; canvas.layers[0].height = height
                for dx in [-10.0, -0.4, 0, 0.4, 10] {
                    for dy in [-10.0, -0.4, 0, 0.4, 10] {
                        try canvas.translate(canvas.layers[0].id, dx: dx, dy: dy)
                        let rect = try canvas.layers[0].rectangle()
                        XCTAssertGreaterThanOrEqual(rect.x, 0)
                        XCTAssertGreaterThanOrEqual(rect.y, 0)
                        XCTAssertLessThanOrEqual(rect.x + rect.width, 1.000000001)
                        XCTAssertLessThanOrEqual(rect.y + rect.height, 1.000000001)
                    }
                }
            }
        }
        XCTAssertThrowsError(try canvas.translate(UUID(), dx: 0, dy: 0))
        XCTAssertThrowsError(try canvas.translate(canvas.layers[0].id, dx: .nan, dy: 0))
    }

    func testSavedCompositionRoundTripAndRasterReplacement() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf2sAAAAASUVORK5CYII="))
        var design = BookDesign()
        let canvas = CoverCanvas(title: "可编辑", author: "作者", usesPhoto: true)
        try design.setCoverComposition(canvas: canvas, background: png, raster: png)
        let restored = try JSONDecoder().decode(BookDesign.self, from: JSONEncoder().encode(design))
        XCTAssertEqual(restored.restorableCoverComposition?.canvas, canvas)
        XCTAssertEqual(restored.restorableCoverComposition?.backgroundImage, png)
        design.coverImage = nil
        XCTAssertNil(design.savedCoverComposition)
        var invalid = restored
        invalid.coverImage = Data("different".utf8)
        invalid.savedCoverComposition = restored.savedCoverComposition
        XCTAssertNil(invalid.restorableCoverComposition)
        let legacy = try JSONDecoder().decode(BookDesign.self, from: Data("{}".utf8))
        XCTAssertNil(legacy.savedCoverComposition)
        var recipe = TemplateRecipe(); recipe.design = restored
        XCTAssertNil(TemplateEngine.component(recipe, kind: .complete).design?.savedCoverComposition)
        XCTAssertNil(TemplateEngine.component(recipe, kind: .cover).design?.savedCoverComposition)
    }

    func testInvalidTextGeometryAndLayerLimit() throws {
        var canvas = CoverCanvas(title: "书", author: "")
        canvas.layers[0].text = String(repeating: "字", count: 257)
        XCTAssertThrowsError(try canvas.validate())
        canvas.layers[0].text = "正常"
        canvas.layers[0].width = .infinity
        XCTAssertThrowsError(try canvas.validate())
        canvas.layers[0].width = 0.8
        canvas.shade = 1
        XCTAssertThrowsError(try canvas.validate())
        canvas.shade = 0
        canvas.layers = (0..<9).map { CoverTextLayer(text: String($0)) }
        XCTAssertThrowsError(try canvas.validate())
    }
}
