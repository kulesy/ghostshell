#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellScreens

/// The page fades a disabled button once (`disabled:opacity-50`), so each pixel of one is halfway between the enabled pixel and what is behind it.
@MainActor
final class GhostButtonFadeTests: XCTestCase {
    private func render(_ label: some View, enabled: Bool, dark: Bool, size: GhostButtonStyle.Size) -> NSBitmapImageRep {
        shoot(Button {} label: { label }.buttonStyle(.ghost(.primary, size: size)), enabled: enabled, dark: dark)
    }

    private func shoot(_ button: some View, enabled: Bool, dark: Bool) -> NSBitmapImageRep {
        let view = button
            .disabled(!enabled)
            .frame(width: 240, height: 100)
            .background(Color(white: 0.5))
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 240, height: 100)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    private func grey(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Double {
        let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
        return (c.redComponent + c.greenComponent + c.blueComponent) / 3 * 255
    }

    /// How much of the way from what is behind the button to its enabled look a disabled pixel is, found for the fill and for the label's strongest pixel.
    private func assertFadesOnce(_ label: some View, size: GhostButtonStyle.Size, dark: Bool, _ what: String) {
        let on = render(label, enabled: true, dark: dark, size: size)
        let off = render(label, enabled: false, dark: dark, size: size)
        let behind = grey(on, on.pixelsWide - 4, on.pixelsHigh / 2)
        let mid = on.pixelsWide / 2
        let top = (0..<on.pixelsHigh).first { abs(grey(on, mid, $0) - behind) > 10 } ?? 0
        let fillAt = (mid, top + 6)
        let fillOn = grey(on, fillAt.0, fillAt.1)
        let right = (mid..<on.pixelsWide).first { abs(grey(on, $0, on.pixelsHigh / 2) - behind) < 1 } ?? mid
        let reach = right - mid - 6
        var glyph = fillAt
        var strongest = 0.0
        for y in (top + 6)..<(on.pixelsHigh - top - 6) { for x in (mid - reach)..<(mid + reach) where abs(grey(on, x, y) - fillOn) > strongest {
            strongest = abs(grey(on, x, y) - fillOn); glyph = (x, y)
        } }
        func shown(_ at: (Int, Int)) -> Double { (behind - grey(off, at.0, at.1)) / (behind - grey(on, at.0, at.1)) }
        XCTAssertGreaterThan(strongest, 40, "\(what): no label found")
        XCTAssertEqual(shown(fillAt), 0.5, accuracy: 0.08, "\(what) in \(dark ? "dark" : "light"): the fill is not faded by half")
        XCTAssertEqual(shown(glyph), shown(fillAt), accuracy: 0.08, "\(what) in \(dark ? "dark" : "light"): the label is faded more than the fill")
    }

    func testADisabledIconButtonFadesOnce() {
        for dark in [false, true] { assertFadesOnce(PageIcon(.play, size: 15), size: .icon, dark: dark, "the Run icon") }
    }

    func testADisabledTextButtonFadesOnce() {
        for dark in [false, true] { assertFadesOnce(Text("Send answers"), size: .regular, dark: dark, "the Send answers label") }
    }

    func testTheSendDiscsStyleLeavesADisabledLabelAlone() {
        let button = Button {} label: { Circle().fill(.black).frame(width: 40, height: 40) }.buttonStyle(SolidStyle())
        let on = shoot(button, enabled: true, dark: false), off = shoot(button, enabled: false, dark: false)
        XCTAssertEqual(grey(off, off.pixelsWide / 2, off.pixelsHigh / 2), grey(on, on.pixelsWide / 2, on.pixelsHigh / 2), accuracy: 2)
    }

    func testADisabledPanelHeadButtonFadesOnce() {
        for dark in [false, true] {
            let button = PanelHeadButton(label: "Clear", symbol: "trash", shape: .trash) {}
            let on = shoot(button, enabled: true, dark: dark), off = shoot(button, enabled: false, dark: dark)
            let behind = grey(on, 4, 4)
            let pixels = (0..<on.pixelsHigh).flatMap { y in (0..<on.pixelsWide).map { ($0, y) } }
            let ink = pixels.max { abs(grey(on, $0.0, $0.1) - behind) < abs(grey(on, $1.0, $1.1) - behind) }!
            XCTAssertGreaterThan(abs(grey(on, ink.0, ink.1) - behind), 40, "no icon found")
            XCTAssertEqual((behind - grey(off, ink.0, ink.1)) / (behind - grey(on, ink.0, ink.1)), 0.5, accuracy: 0.08, "the icon is faded more than once in \(dark ? "dark" : "light")")
        }
    }
}
#endif
