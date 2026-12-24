import Foundation
import XCTest
@testable import BookCore

final class FrontPageEditingTests: XCTestCase {
    private let context = FrontPageContext(title: "实际书名", author: "实际作者")

    func testStagedReplacementPreservesOtherPagesAndRejectsConflict() throws {
        let original = FrontPage.illustratedPreset(), other = FrontPage.qidianPreset()
        var candidate = original
        candidate.blocks?[0].name = "新标题"
        let result = try FrontPageEditing.replacing(original, with: candidate, in: [original, other], context: context)
        XCTAssertEqual(result[0].blocks?.first?.name, "新标题")
        XCTAssertEqual(original.blocks?.first?.name, "顶部来源")
        XCTAssertEqual(result[1].pageID, other.pageID)
        XCTAssertThrowsError(try FrontPageEditing.replacing(original, with: candidate, in: result, context: context))
        XCTAssertThrowsError(try FrontPageEditing.replacing(original, with: candidate, in: [other], context: context))
        candidate.pageID = UUID()
        XCTAssertThrowsError(try FrontPageEditing.replacing(original, with: candidate, in: [original, other], context: context))
    }

    func testDuplicateAndMoveKeepIndependentIdentities() throws {
        let page = FrontPage.illustratedPreset()
        let copies = try FrontPageEditing.duplicatePage(XCTUnwrap(page.pageID), in: [page])
        XCTAssertEqual(copies.count, 2)
        XCTAssertNotEqual(copies[0].pageID, copies[1].pageID)
        let originalIDs = Set((copies[0].blocks ?? []).map(\.id))
        let copyIDs = Set((copies[1].blocks ?? []).map(\.id))
        XCTAssertTrue(originalIDs.isDisjoint(with: copyIDs))
        let grids = (copies[0].blocks ?? []).flatMap(\.items).map(\.id)
        let copyGrids = (copies[1].blocks ?? []).flatMap(\.items).map(\.id)
        XCTAssertTrue(Set(grids).isDisjoint(with: Set(copyGrids)))
        let first = try XCTUnwrap(page.blocks?.first?.id)
        let second = try XCTUnwrap(page.blocks?.dropFirst().first?.id)
        let moved = try FrontPageEditing.movingBlock(first, by: 1, in: page)
        XCTAssertEqual(moved.blocks?.first?.id, second)
        XCTAssertEqual(moved.blocks?.dropFirst().first?.id, first)
        XCTAssertThrowsError(try FrontPageEditing.movingBlock(first, by: -1, in: page))
    }

    func testInvalidCandidateAndPageCount() throws {
        let original = FrontPage.qidianPreset()
        var candidate = original
        candidate.blocks?[0].size = 99
        XCTAssertThrowsError(try FrontPageEditing.replacing(original, with: candidate, in: [original], context: context))
        let pages = (0..<12).map { _ in FrontPage.qidianPreset() }
        XCTAssertThrowsError(try FrontPageEditing.duplicatePage(XCTUnwrap(pages[0].pageID), in: pages))
    }
}
