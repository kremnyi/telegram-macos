import XCTest
import Foundation
@testable import RichTextEditorViews
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasNavigationTests: AppKitTestCase {
    private func caretPositions(in region: LeafTextRegion) -> [Int] {
        var offset = region.globalStart
        var positions = [offset]
        for character in region.layout.attributedString.string {
            offset += String(character).utf16.count
            positions.append(offset)
        }
        return positions
    }

    func testLineCommandsUseTheWrappedLineAndKeepTheSelectionAnchor() throws {
        let view = makeCanvas([para("a", String(repeating: "Hello שלום 👩🏽‍🚀 world ", count: 8)), para("b")], width: 210)
        let box = view.boxes[0]
        let middle = box.textStart + box.textLength / 2 + 2
        let y = view.caretRect(forGlobal: middle).minY
        let positions = caretPositions(in: try XCTUnwrap(view.allLeafRegions().first))
        let line = positions.filter { abs(view.caretRect(forGlobal: $0).minY - y) < 0.5 }
        let start = try XCTUnwrap(line.first), end = try XCTUnwrap(line.last)
        XCTAssertGreaterThan(start, box.textStart)
        XCTAssertLessThan(end, box.textStart + box.textLength)
        for (name, target) in [("BeginningOfLine", start), ("EndOfLine", end), ("LeftEndOfLine", start), ("RightEndOfLine", end),
                               ("BeginningOfDocument", box.textStart), ("EndOfDocument", view.boxes[1].textStart)] {
            view.setCaret(global: middle)
            XCTAssertTrue(view.performCommand("moveTo\(name)AndModifySelection:"))
            XCTAssertEqual(view.anchor, middle, name)
            XCTAssertEqual(view.head, target, name)
            view.setCaret(global: middle)
            XCTAssertTrue(view.performCommand("moveTo\(name):"))
            XCTAssertEqual(view.anchor, target, name)
            XCTAssertEqual(view.head, target, name)
        }
    }

    func testHorizontalMovementAcrossGraphemesAndQuoteAuthor() throws {
        let view = DocumentCanvasSession()
        view.setBlocks([
            para("p", "a😀"),
            .pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "b")], author: [TextRun(text: "👩‍💻c")])),
            para("end", "d")
        ], width: 320)
        let regions = view.allLeafRegions()
        XCTAssertEqual(regions.count, 4)
        let positions = regions.flatMap(caretPositions)
        view.setCaret(global: try XCTUnwrap(positions.first))
        for position in positions.dropFirst() {
            XCTAssertTrue(view.performCommand("moveRight:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
        }
        for position in positions.reversed().dropFirst() {
            XCTAssertTrue(view.performCommand("moveLeft:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
        }
    }

    func testDeleteCommandsStopAtTheWordAndTheLineAndJoinParagraphsAtTheirEdges() {
        let text = "one two three"
        for (command, offset, left, caret) in [("WordBackward", 7, "one  three", 4), ("WordForward", 4, "one  three", 4), ("ToBeginningOfLine", 8, "three", 0),
                                               ("ToEndOfLine", 7, "one two", 7), ("WordForward", 13, "one two threeBeta", 13)] {
            let view = makeCanvas([para("a", text), para("b", "Beta")])
            view.setCaret(global: view.boxes[0].textStart + offset)
            XCTAssertTrue(view.performCommand("delete\(command):"), command)
            XCTAssertEqual(view.boxes[0].textLayout.attributedString.string, left, command)
            XCTAssertEqual(view.head, view.boxes[0].textStart + caret, command)
        }
    }

    func testParagraphPageAndColumnMovement() {
        let view = makeCanvas([para("a", "a long first line"), para("b", "b"), para("c", "a long third line")] + (0..<60).map { para("\($0)", "row") }, height: 200)
        let starts = view.boxes.map(\.textStart)
        view.setCaret(global: starts[1] + 1)
        for (command, target) in [("moveParagraphBackward:", starts[1]), ("moveParagraphBackward:", starts[0]), ("moveToNextParagraph:", starts[1])] {
            XCTAssertTrue(view.performCommand(command))
            XCTAssertEqual(view.head, target, command)
        }
        view.setCaret(global: starts[0] + 10)
        for _ in 0..<2 { XCTAssertTrue(view.performCommand("moveDown:")) }
        XCTAssertEqual(view.head, starts[2] + 10, accuracy: 1)
        XCTAssertTrue(view.performCommand("pageDownAndModifySelection:"))
        XCTAssertGreaterThan(view.head, starts[5])
        XCTAssertLessThan(view.head, view.lastRenderableGlobal())
        for (command, target) in [("pageUp:", view.firstRenderableGlobal()), ("pageDown:", view.lastRenderableGlobal())] {
            for _ in 0..<30 { XCTAssertTrue(view.performCommand(command)) }
            XCTAssertEqual(view.head, target, command)
        }
    }

    func test_rightAtBlockEnd_jumpsToNextBlockStart() {
        let v = twoParagraphCanvas()
        let endOfA = v.boxes[0].textStart + v.boxes[0].textLength
        let next = v.nextTextPosition(after: endOfA)
        XCTAssertEqual(next, v.boxes[1].textStart)
    }

    func test_leftAtBlockStart_jumpsToPrevBlockEnd() {
        let v = twoParagraphCanvas()
        let prev = v.prevTextPosition(before: v.boxes[1].textStart)
        XCTAssertEqual(prev, v.boxes[0].textStart + v.boxes[0].textLength)
    }

    func testHorizontalArrowsCollapseSelectionToItsEdgesInEitherDirection() {
        let view = twoParagraphCanvas()
        let start = view.boxes[0].textStart + 1
        for end in [start + 2, view.boxes[1].textStart + 2] {
            for (anchor, head) in [(start, end), (end, start)] {
                view.setCaret(global: anchor)
                view.setSelectionHead(global: head)
                XCTAssertTrue(view.performCommand("moveLeft:"))
                XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: 0))
                view.setCaret(global: anchor)
                view.setSelectionHead(global: head)
                XCTAssertTrue(view.performCommand("moveRight:"))
                XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0))
            }
        }
    }

    func testCharacterMovementAndSelectionSkipWholeGraphemes() {
        for character in ["😀", "👩🏽‍🚀", "🇦🇪", "e\u{301}", "1️⃣"] {
            let view = twoParagraphCanvas()
            view.setCaret(global: view.boxes[0].textStart + 1)
            let start = view.head
            view.commitText(character)
            let end = start + character.utf16.count
            XCTAssertTrue(view.performCommand("moveLeft:"))
            XCTAssertEqual(view.head, start, character)
            view.setCaret(global: start)
            XCTAssertTrue(view.performCommand("moveRight:"))
            XCTAssertEqual(view.head, end, character)
            view.setCaret(global: end)
            XCTAssertTrue(view.performCommand("moveLeftAndModifySelection:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: end - start), character)
            XCTAssertTrue(view.performCommand("moveRightAndModifySelection:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0), character)
        }
    }

    func testBackspaceRemovesOneGraphemeAndUndoRestoresTheCaret() {
        for character in ["😀", "👩🏽‍🚀", "🇦🇪", "e\u{301}", "1️⃣"] {
            let view = twoParagraphCanvas()
            let start = view.boxes[0].textStart + 1
            view.setCaret(global: start)
            view.commitText(character)
            let manager = UndoManager()
            manager.groupsByEvent = false
            view.undoManagerOverride = manager
            manager.beginUndoGrouping()
            view.deleteBackward(nil)
            manager.endUndoGrouping()
            XCTAssertEqual(view.boxes[0].textLayout.attributedString.string, "Alpha")
            XCTAssertEqual(view.head, start)
            manager.undo()
            XCTAssertEqual(view.boxes[0].textLayout.attributedString.string, "A\(character)lpha")
            XCTAssertEqual(view.head, start + character.utf16.count)
        }
    }

    func test_downFromFirstBlock_landsInSecondBlock() {
        let v = twoParagraphCanvas()
        let down = v.verticalPosition(from: v.boxes[0].textStart + 1, down: true)
        XCTAssertNotNil(v.box(containingGlobal: down))
        XCTAssertEqual(v.box(containingGlobal: down)!.box.id, BlockID("b"))
    }

    func test_toggleBold_overSelectionInABlock() {
        let v = twoParagraphCanvas()
        v.anchor = v.boxes[0].textStart; v.head = v.boxes[0].textStart + 5
        v.toggleBold()
        XCTAssertTrue((v.boxes[0] as! BlockBox).currentParagraph().runs.allSatisfy { $0.attributes.bold })
    }

    func testVerticalMovementAtTheEdgeInsertsOneBodyParagraphNextToAStyledBlock() {
        let quote = para("q", "quote line", style: .heading2), body = para("b", "body"), title = para("h", "Title", style: .heading1)
        for (blocks, down) in [([quote, body], false), ([title], false), ([body, quote], true)] {
            let view = makeCanvas(blocks, width: 300, height: 200)
            let styled = down ? view.boxes[view.boxes.count - 1] : view.boxes[0]
            view.setCaret(global: down ? styled.textStart + styled.textLength : styled.textStart)
            for _ in 0..<2 {
                XCTAssertTrue(view.performCommand(down ? "moveDown:" : "moveUp:"))
                XCTAssertEqual(view.boxes.count, blocks.count + 1)
                let inserted = down ? view.boxes[view.boxes.count - 1] : view.boxes[0]
                XCTAssertEqual((inserted as? BlockBox)?.style, .body)
                XCTAssertEqual(inserted.textLength, 0)
                XCTAssertEqual(view.boxes[down ? view.boxes.count - 2 : 1].id, styled.id)
                XCTAssertEqual(view.head, inserted.textStart)
            }
        }
    }

    func testVerticalMovementInsertsNothingAtAPlainEdgeOrBetweenBlocks() {
        for down in [false, true] {
            let view = twoParagraphCanvas()
            view.setCaret(global: down ? view.boxes[1].textStart + view.boxes[1].textLength : view.boxes[0].textStart)
            XCTAssertTrue(view.performCommand(down ? "moveDown:" : "moveUp:"))
            XCTAssertEqual(view.boxes.count, 2)
        }
        let view = makeCanvas([para("q", "quote line", style: .heading2), para("b", "body")], width: 300, height: 200)
        view.setCaret(global: view.boxes[1].textStart + 1)
        XCTAssertTrue(view.performCommand("moveUp:"))
        XCTAssertEqual(view.boxes.count, 2)
        XCTAssertEqual(view.box(containingGlobal: view.head)?.box.id, BlockID("q"))
    }
}
