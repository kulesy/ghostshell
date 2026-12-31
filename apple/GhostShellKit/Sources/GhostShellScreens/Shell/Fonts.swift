import CoreText
import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Geist and Geist Mono, the page's fonts, scaled with Dynamic Type like the system styles.
// NOTE: [11 Nov 2026] EK - Only the latin files ship, copied from public/vendor. Text outside them falls back to the system font,
// as the page does without its latin-ext file. Add the latin-ext files here if that fallback shows.
public extension Font {
    static func geist(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        GhostFace.sans(size, weight: weight, relativeTo: style).font
    }

    static func geistMono(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        GhostFace.mono(size, weight: weight, relativeTo: style).font
    }
}

/// A Geist face with what it takes to draw it slanted. The page ships no italic face, so WebKit slants the upright one itself, and SwiftUI's `italic()` does nothing for a custom family.
struct GhostFace {
    var family: String
    var size: CGFloat
    var weight: Font.Weight
    var style: Font.TextStyle

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> GhostFace {
        GhostFace(family: GhostFonts.sans, size: size, weight: weight, style: style)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> GhostFace {
        GhostFace(family: GhostFonts.mono, size: size, weight: weight, style: style)
    }

    var font: Font {
        GhostFonts.register()
        return .custom(family, size: size, relativeTo: style).weight(weight)
    }

    /// The face skewed the way WebKit's synthetic oblique skews it, at `weight`.
    func oblique(weight: Font.Weight) -> Font {
        GhostFonts.register()
        var slant = CGAffineTransform(a: 1, b: 0, c: tan(GhostFonts.obliqueDegrees * .pi / 180), d: 1, tx: 0, ty: 0)
        // Copies the regular face, so the slanted run keeps its line metrics and a line holding it is no taller.
        let base = CTFontCreateWithName(family as CFString, scaledSize, nil)
        let attributes: [CFString: Any] = [kCTFontVariationAttribute: [GhostFonts.weightAxis: GhostFonts.axisValue(weight)]]
        let variation = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return Font(CTFontCreateCopyWithAttributes(base, scaledSize, &slant, variation))
    }

    /// What a CSS line box of `height` adds to the face's own line.
    func leading(in height: CGFloat) -> CGFloat { max(0, height - lineHeight) }

    /// The height SwiftUI gives one line at the size before Dynamic Type, so larger text keeps its leading. macOS rounds the ascent, descent and
    /// leading to whole points each. iOS rounds their sum up to a device pixel.
    var lineHeight: CGFloat {
        GhostFonts.register()
        let base = CTFontCreateWithName(family as CFString, size, nil)
        #if os(iOS)
        let scale = UITraitCollection.current.displayScale
        let pixels = scale > 0 ? scale : 3
        return ((CTFontGetAscent(base) + CTFontGetDescent(base) + CTFontGetLeading(base)) * pixels - 0.01).rounded(.up) / pixels
        #else
        return CTFontGetAscent(base).rounded() + CTFontGetDescent(base).rounded() + CTFontGetLeading(base).rounded()
        #endif
    }

    /// How wide `text` sets in this face at `weight`, read from CoreText so a view can leave room for a drawn box before the text is laid out.
    func width(of text: String, weight: Font.Weight? = nil) -> CGFloat {
        GhostFonts.register()
        let base = CTFontCreateWithName(family as CFString, scaledSize, nil)
        let variation = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [GhostFonts.weightAxis: GhostFonts.axisValue(weight ?? self.weight)]] as CFDictionary)
        let font = CTFontCreateCopyWithAttributes(base, scaledSize, nil, variation)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    /// A CoreText font does not follow Dynamic Type by itself.
    private var scaledSize: CGFloat {
        #if os(iOS)
        UIFontMetrics(forTextStyle: Self.uiStyle(style)).scaledValue(for: size)
        #else
        size
        #endif
    }

    #if os(iOS)
    private static func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .caption: .caption1
        case .caption2: .caption2
        case .headline: .headline
        default: .body
        }
    }
    #endif
}

extension View {
    /// A CSS `line-height`: the extra over the font's own line is leading between lines and half of it above and below.
    func cssLine(_ face: GhostFace, _ height: CGFloat) -> some View {
        let extra = face.leading(in: height)
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }
}

enum GhostFonts {
    static let sans = "Geist"
    static let mono = "Geist Mono"
    /// WebKit's `syntheticObliqueAngle`.
    static let obliqueDegrees: Double = 14
    /// The variable font's `wght` axis.
    static let weightAxis = NSNumber(value: 0x7767_6874)

    static func axisValue(_ weight: Font.Weight) -> NSNumber {
        switch weight {
        case .ultraLight: 100
        case .thin: 200
        case .light: 300
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        case .heavy: 800
        case .black: 900
        default: 400
        }
    }

    private static let registered: Bool = {
        guard let folder = Bundle.module.url(forResource: "Fonts", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return false }
        let fonts = files.filter { $0.pathExtension == "woff2" }
        CTFontManagerRegisterFontURLs(fonts as CFArray, .process, true, nil)
        return !fonts.isEmpty
    }()

    /// Registers the bundled files with CoreText on first use. True when they were found.
    @discardableResult static func register() -> Bool { registered }
}
