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
        var axis = Axis.horizontal
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text("release").font(.geist(16)).foregroundStyle(Color.black).frame(height: 40, alignment: .leading)
                TextField("", text: $text, axis: axis).textFieldStyle(.plain).font(.geist(16)).foregroundStyle(Color.black).fieldSurface(surface, tint: tint).frame(height: 40)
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
        try await settle(host)
        return (window, host)
    }

    private func settle(_ host: NSView) async throws {
        for _ in 0..<20 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
    }

    private func picture(_ host: NSView) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// How much heavier the field's text is than the Text's above it.
    private func weight(_ host: NSView) throws -> Double {
        let rep = try picture(host)
        return ink(rep, rows: rep.pixelsHigh / 2..<rep.pixelsHigh) / ink(rep, rows: 0..<rep.pixelsHigh / 2)
    }

    /// The first column where the field's text has a pixel darker than mid grey.
    private func start(_ host: NSView) throws -> Int {
        let rep = try picture(host)
        for x in 0..<rep.pixelsWide { for y in rep.pixelsHigh / 2..<rep.pixelsHigh {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent < 0.5 { return x }
        } }
        return -1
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
        for axis in [Axis.horizontal, .vertical] {
            let (window, host) = try await show(Pair(surface: .white, axis: axis))
            defer { window.orderOut(nil) }
            let field = try XCTUnwrap(field(in: host))
            XCTAssertTrue(field.drawsBackground, "\(axis)")
            XCTAssertNil(field.currentEditor(), "the heavy text only shows while the field isn't being edited")
            // Unfilled, the field's text came out about 24% heavier than Text's.
            XCTAssertEqual(try weight(host), 1, accuracy: 0.05, "\(axis)")
        }
    }

    func testTheFillHoldsOnceEditingEnds() async throws {
        GhostFonts.register()
        for axis in [Axis.horizontal, .vertical] {
            let (window, host) = try await show(Pair(surface: .white, axis: axis))
            defer { window.orderOut(nil) }
            let field = try XCTUnwrap(field(in: host))
            let resting = try start(host)
            XCTAssertTrue(window.makeFirstResponder(field))
            // The caret at the end, so no selection is drawn behind the text.
            field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            try await settle(host)
            XCTAssertNotNil(field.currentEditor(), "\(axis)")
            // A fill under the editor moved the text 2pt in, and the editor draws it at Text's weight without one.
            XCTAssertFalse(field.drawsBackground, "\(axis)")
            XCTAssertEqual(try start(host), resting, accuracy: 1, "\(axis)")
            XCTAssertTrue(window.makeFirstResponder(nil))
            // A picture taken in the same turn, as the Mac shots take one straight after the search layer gives up its focus.
            XCTAssertTrue(field.drawsBackground, "\(axis)")
            XCTAssertEqual(try weight(host), 1, accuracy: 0.05, "\(axis)")
            try await settle(host)
            XCTAssertNil(field.currentEditor(), "\(axis)")
            XCTAssertTrue(field.drawsBackground, "\(axis)")
            XCTAssertEqual(try weight(host), 1, accuracy: 0.05, "\(axis)")
        }
    }

    func testTheFillIsTheGroundWithTheTintOverItAndFollowsTheAppearance() async throws {
        let tint = Color.ghost.input.opacity(0.3)
        let (window, host) = try await show(Pair(surface: Color.ghost.card, tint: tint), appearance: .darkAqua)
        defer { window.orderOut(nil) }
        for (name, scheme) in [(NSAppearance.Name.darkAqua, ColorScheme.dark), (.aqua, .light)] {
            window.appearance = NSAppearance(named: name)
            try await settle(host)
            let rep = try picture(host)
            // Right of the typed word, in the field's row. The picture holds sRGB values but is labelled with another colour space, so its numbers are read as they are.
            let pixel = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide * 9 / 10, y: rep.pixelsHigh * 3 / 4))
            var env = EnvironmentValues()
            env.colorScheme = scheme
            let ground = Color.ghost.card.resolve(in: env), over = tint.resolve(in: env)
            XCTAssertEqual(pixel.redComponent, CGFloat(over.red * over.opacity + ground.red * (1 - over.opacity)), accuracy: 0.02, "\(scheme) in \(rep.colorSpace.localizedName ?? "?")")
            XCTAssertEqual(pixel.blueComponent, CGFloat(over.blue * over.opacity + ground.blue * (1 - over.opacity)), accuracy: 0.02, "\(scheme) in \(rep.colorSpace.localizedName ?? "?")")
        }
    }
}
#endif
