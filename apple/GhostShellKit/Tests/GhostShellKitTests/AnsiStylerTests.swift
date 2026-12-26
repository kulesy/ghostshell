import SwiftUI
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// What the styler draws from a parsed look; the parsing itself is in TerminalAnsiTests.
final class AnsiStylerTests: XCTestCase {
    private let esc = "\u{1B}"

    private func fonts(_ text: String) -> [Font?] {
        let lines = TerminalAnsi.render([TerminalChunk(stream: "out", text: text)]).lines
        return AnsiStyler(.light).line(lines[0]).runs.map(\.font)
    }

    func testItalicTextIsDrawnInAnItalicFont() {
        let drawn = fonts("a\(esc)[3mb\(esc)[23mc")
        XCTAssertEqual(drawn, [ChatStyle.terminal, ChatStyle.terminalFace.oblique(weight: .regular), ChatStyle.terminal])
    }

    func testBoldItalicTextKeepsBoth() {
        XCTAssertEqual(fonts("\(esc)[1;3mx"), [ChatStyle.terminalFace.oblique(weight: .bold)])
    }
}
