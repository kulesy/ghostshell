#if DEBUG
import SwiftUI
import WatchKit
import WidgetKit

/// Every complication slot in full colour and tinted, at this watch's slot sizes, so one Simulator shot shows them without a watch face.
struct ComplicationGallery: View {
    var body: some View {
        // Apple's complication sizes for a 40mm watch and a 45mm one, from the Human Interface Guidelines.
        let large = WKInterfaceDevice.current().screenBounds.width > 180
        let circular: CGFloat = large ? 50 : 42
        let corner: CGFloat = large ? 38 : 32
        let rectangular = large ? CGSize(width: 178, height: 56) : CGSize(width: 150, height: 47)
        ScrollView {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach([false, true], id: \.self) { masked(.accessoryCircular, $0, circular) }
                    ForEach([false, true], id: \.self) { masked(.accessoryCorner, $0, corner) }
                }
                HStack {
                    Text("circular")
                    Spacer()
                    Text("corner")
                }
                .font(.system(size: 9)).foregroundStyle(.secondary)
                ForEach([false, true], id: \.self) { tinted in
                    slot(.accessoryRectangular, tinted).frame(width: rectangular.width, height: rectangular.height)
                }
                HStack(spacing: 8) {
                    Text("inline").font(.system(size: 9)).foregroundStyle(.secondary)
                    // The face tints inline text itself, so the gallery does it here.
                    ForEach([false, true], id: \.self) { tinted in
                        slot(.accessoryInline, tinted).foregroundStyle(tinted ? Color.orange : .white)
                    }
                }
                .font(.footnote)
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private func slot(_ family: WidgetFamily, _ tinted: Bool) -> some View {
        ComplicationView(family: family, tinted: tinted).tint(.orange)
    }

    // The face masks the circular and corner slots to a circle.
    private func masked(_ family: WidgetFamily, _ tinted: Bool, _ side: CGFloat) -> some View {
        slot(family, tinted).frame(width: side, height: side).clipShape(Circle())
    }
}
#endif
