#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellScreens

@MainActor
final class FieldSurfaceTests: XCTestCase {
    private struct Pair: View {
        @State var text = "release"
        let surface: Color
        var tint = Color.clear
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text("release").font(.geist(16)).foregroundStyle(Color.black).frame(height: 40, alignment: .leading)
                TextField("", text: $text).textFieldStyle(.plain).font(.geist(16)).foregroundStyle(Color.black).fieldSurface(surface, tint: tint).frame(height: 40)
            }
            .padding(.horizontal, 20)
            .frame(width: 300, height: 80, alignment: .topLeading)
            .background(Color.white)
        }
    }

    private func show(_ view: some View, appearance: NSAppearance.Name = .aqua) async throws -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFront(nil)
        for _ in 0..<20 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        return (window, host)
    }

    private func field(in view: NSView) -> NSTextField? {
        (view as? NSTextField) ?? view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    /// The sum of how dark each pixel is, over the rows of one half of the picture.
    private func ink(_ rep: NSBitmapImageRep, rows: Range<Int>) -> Double {
        var total = 0.0
        for y in rows { for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            total += 1 - (0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent)
        } }
        return total
    }

    func testAFilledFieldDrawsItsTextAtTheWeightTextDoes() async throws {
        GhostFonts.register()
        let (window, host) = try await show(Pair(surface: .white))
        defer { window.orderOut(nil) }
        let field = try XCTUnwrap(field(in: host))
        XCTAssertTrue(field.drawsBackground)
        XCTAssertNil(field.currentEditor(), "the heavy text only shows while the field isn't being edited")
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let text = ink(rep, rows: 0..<rep.pixelsHigh / 2), typed = ink(rep, rows: rep.pixelsHigh / 2..<rep.pixelsHigh)
        // Unfilled, the field's text came out about 24% heavier than Text's.
        XCTAssertEqual(typed / text, 1, accuracy: 0.05)
    }

    func testTheFillIsTheGroundInTheWindowsAppearanceWithTheTintOverIt() async throws {
        let tint = Color.ghost.input.opacity(0.3)
        let (window, host) = try await show(Pair(surface: Color.ghost.card, tint: tint), appearance: .darkAqua)
        defer { window.orderOut(nil) }
        let fill = try XCTUnwrap(field(in: host)?.backgroundColor?.usingColorSpace(.sRGB))
        var dark = EnvironmentValues()
        dark.colorScheme = .dark
        let ground = Color.ghost.card.resolve(in: dark), over = tint.resolve(in: dark)
        XCTAssertEqual(fill.redComponent, CGFloat(over.red * over.opacity + ground.red * (1 - over.opacity)), accuracy: 0.005)
        XCTAssertEqual(fill.blueComponent, CGFloat(over.blue * over.opacity + ground.blue * (1 - over.opacity)), accuracy: 0.005)
        XCTAssertEqual(fill.alphaComponent, 1)
    }
}
#endif
