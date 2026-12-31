#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellScreens

/// SwiftUI's own layout has to land on the page's line heights, because the gap between lines rests on how tall it draws a Geist line.
@MainActor
final class LineBoxTests: XCTestCase {
    private func height(_ lines: Int, _ face: GhostFace, _ line: CGFloat) -> CGFloat {
        let text = Array(repeating: "Hxg", count: lines).joined(separator: "\n")
        return NSHostingController(rootView: Text(verbatim: text).font(face.font).cssLine(face, line).fixedSize()).sizeThatFits(in: CGSize(width: 1000, height: 1000)).height
    }

    func testLinesSitThePagesLineHeightApart() {
        let boxes: [(String, GhostFace, CGFloat)] = [
            ("reply", ChatStyle.bodyFace, ChatStyle.replyLine), ("thought", ChatStyle.bodyFace, ChatStyle.thinkLine), ("code", ChatStyle.monoFace, ChatStyle.codeLine),
            ("notice", ChatStyle.bodyFace, ChatStyle.noticeLine), ("card reply", ChatStyle.nestedFace, ChatStyle.nestedLine), ("tool output", ChatStyle.monoSmallFace, ChatStyle.ioLine), ("command", ChatStyle.monoFace, ChatStyle.commandLine),
        ]
        for (name, face, line) in boxes {
            XCTAssertEqual(height(1, face, line), line, accuracy: 0.5, "one line of \(name)")
            XCTAssertEqual((height(5, face, line) - height(1, face, line)) / 4, line, accuracy: 0.25, "the step between lines of \(name)")
        }
    }

    /// A taller code font would push the card reply lines that hold inline code further apart than the rest.
    func testInlineCodeIsNoTallerThanACardReply() {
        XCTAssertEqual(ChatStyle.monoFace.lineHeight, ChatStyle.nestedFace.lineHeight, accuracy: 0.01)
    }
}
#endif
