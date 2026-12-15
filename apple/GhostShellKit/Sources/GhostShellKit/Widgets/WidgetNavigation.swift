import Foundation

/// What a widget's web view may navigate to, and when it has left. The host page loads once as `about:blank`. A frame may load `about:srcdoc` or `about:blank`,
/// which is also how a frame the widget makes for itself starts. A frame sent to any other address is closed before it loads. The widget's own frame loading a second
/// time, to any address, closes it too: the web page counts the load events of that one frame, and the host page tells the app each time (`frameLoaded`).
public struct WidgetNavigation: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable { case allow, cancel, close }

    private var hostLoaded = false
    private var frameLoads = 0

    public init() {}

    /// `inNewWindow` is true when the navigation has no frame to land in, such as a request to open a window.
    public mutating func decide(url: URL?, mainFrame: Bool, inNewWindow: Bool) -> Verdict {
        if inNewWindow { return .cancel }
        let address = url?.absoluteString.lowercased() ?? ""
        if mainFrame {
            guard !hostLoaded, address == "about:blank" else { return .close }
            hostLoaded = true
            return .allow
        }
        return address == "about:srcdoc" || address == "about:blank" ? .allow : .close
    }

    /// The host page saw the widget's frame finish a load. The first is the widget's document and any later one means it navigated its own frame.
    public mutating func frameLoaded() -> Verdict {
        frameLoads += 1
        return frameLoads > 1 ? .close : .allow
    }
}
