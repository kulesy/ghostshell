// Drives a running app through its accessibility tree, by exact pid. shots.mjs compiles this into apple/build/ax.
// Apart from `keys`, `click` and `hover`, it sends no key or mouse event and never activates the app, so the app can stay in the background.
//
//   ax tree  <pid>                          every node under the first standard window, depth first, as JSON
//   ax act   <pid> <target> [action]        perform an action (default AXPress). A name the app gave an action works too
//   ax set   <pid> <target> <attr> <json>   set an attribute: a string, number, boolean or a [x, y] / [w, h] pair
//   ax type  <pid> <text>                   append text to the focused element's value
//   ax menu  <pid> <bar item> <item>        press an item in the app's menu bar
//   ax pick  <pid> <target> <item>          open the target's context menu (AXShowMenu) and press the item
//   ax keys  <pid> <key>...                 the one command that takes the focus: activate the app, send the keys to it, give the focus back
//   ax click <pid> <x> <y> [modifier]...    takes the focus like keys: move the pointer to the screen point, then press and release the left button with the modifiers held
//   ax hover <pid> <x> <y>                  the same, with the pointer left resting on the point and no button pressed
//   ax quit  <pid>                          ask the app to quit, as the Dock would
//   ax front                                the pid of the frontmost app
//
// A <target> is "focused", or a JSON array of child indexes down from the window ([] is the window itself).
import AppKit
import ApplicationServices

func out(_ v: Any) { FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]) + Data("\n".utf8)) }
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(2) }
func json(_ s: String) -> Any { (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed])) ?? fail("not JSON: \(s)") }

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
// A scroll area's bars are not in its children. They are added after them, so shots.mjs can find the chat's bar.
func children(_ e: AXUIElement) -> [AXUIElement] {
    var all = (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    guard (attr(e, kAXRoleAttribute) as? String) == "AXScrollArea" else { return all }
    for name in ["AXHorizontalScrollBar", "AXVerticalScrollBar"] {
        if let bar = attr(e, name), !all.contains(where: { CFEqual($0, bar) }) { all.append(bar as! AXUIElement) }
    }
    return all
}

func plain(_ v: AnyObject?) -> Any? {
    guard let v else { return nil }
    if let s = v as? String { return s }
    // A view with unbounded content reports an infinite number, which JSON cannot hold and which would fail the whole tree.
    if let n = v as? NSNumber { return n.doubleValue.isFinite ? n : nil }
    if CFGetTypeID(v) == AXValueGetTypeID() {
        let ax = v as! AXValue
        var p = CGPoint.zero, s = CGSize.zero
        if AXValueGetValue(ax, .cgPoint, &p) { return [p.x, p.y].allSatisfy(\.isFinite) ? [p.x, p.y] : nil }
        if AXValueGetValue(ax, .cgSize, &s) { return [s.width, s.height].allSatisfy(\.isFinite) ? [s.width, s.height] : nil }
    }
    return nil
}

// AXWindows lists only the windows on the current Space, so a window on another Space is found as the main window.
func window(_ app: AXUIElement) -> AXUIElement? {
    let main = attr(app, kAXMainWindowAttribute).map { [$0 as! AXUIElement] } ?? []
    return (((attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []) + main).first { (attr($0, kAXSubroleAttribute) as? String) == "AXStandardWindow" }
}

func target(_ app: AXUIElement, _ spec: String) -> AXUIElement {
    if spec == "focused" {
        guard let f = attr(app, kAXFocusedUIElementAttribute) else { fail("no focused element") }
        return f as! AXUIElement
    }
    guard var e = window(app) else { fail("no window") }
    for i in json(spec) as! [Int] {
        let c = children(e)
        guard i < c.count else { fail("stale path \(spec)") }
        e = c[i]
    }
    return e
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "front" { out(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0); exit(0) }
guard args.count >= 2, let pid = pid_t(args[1]) else { fail("usage: ax <command> <pid> ...") }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)

func result(_ error: AXError) -> Any { ["ok": error == .success, "code": error.rawValue] }

switch args[0] {
case "tree":
    guard let w = window(app) else { out([]); exit(0) }
    let fields = [("role", "AXRole"), ("subrole", "AXSubrole"), ("desc", "AXDescription"), ("title", "AXTitle"), ("value", "AXValue"), ("help", "AXHelp"),
                 ("id", "AXIdentifier"), ("disclosing", "AXDisclosing"), ("orientation", "AXOrientation"), ("focused", "AXFocused"), ("selected", "AXSelected"),
                 ("pos", "AXPosition"), ("size", "AXSize"), ("enabled", "AXEnabled"), ("selectedText", "AXSelectedText")]
    var nodes: [[String: Any]] = []
    func walk(_ e: AXUIElement, _ path: [Int]) {
        var node: [String: Any] = ["path": path]
        for (key, name) in fields { if let v = plain(attr(e, name)) { node[key] = v } }
        nodes.append(node)
        for (i, c) in children(e).enumerated() { walk(c, path + [i]) }
    }
    walk(w, [])
    out(nodes)
case "act":
    guard args.count >= 3 else { fail("usage: ax act <pid> <target> [action]") }
    let element = target(app, args[2]), wanted = args.count > 3 ? args[3] : "AXPress"
    // An app's own named action is listed as "Name:<name>\nTarget:...", so it is found by its name.
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    let named = (names as? [String])?.first { $0.hasPrefix("Name:\(wanted)\n") } ?? wanted
    // SwiftUI reports success for an action the element does not have, so an unlisted name of the app's own fails here.
    if !named.hasPrefix("AX"), !named.hasPrefix("Name:") { out(result(.actionUnsupported)); exit(0) }
    out(result(AXUIElementPerformAction(element, named as CFString)))
case "set":
    guard args.count >= 5 else { fail("usage: ax set <pid> <target> <attr> <json>") }
    let raw = json(args[4])
    var value: CFTypeRef = raw as AnyObject
    if let pair = raw as? [Double], pair.count == 2 {
        var size = CGSize(width: pair[0], height: pair[1]), point = CGPoint(x: pair[0], y: pair[1])
        value = args[3] == "AXSize" ? AXValueCreate(.cgSize, &size)! : AXValueCreate(.cgPoint, &point)!
    } else if let number = raw as? NSNumber {
        value = CFGetTypeID(number) == CFBooleanGetTypeID() ? number : NSNumber(value: number.doubleValue)
    }
    out(result(AXUIElementSetAttributeValue(target(app, args[2]), args[3] as CFString, value)))
case "type":
    guard args.count >= 3 else { fail("usage: ax type <pid> <text>") }
    let field = target(app, "focused")
    // A secure field reads back empty, so the text becomes its whole value.
    let current = attr(field, kAXValueAttribute) as? String ?? ""
    out(result(AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, (current + args[2]) as CFString)))
case "menu":
    guard args.count >= 4 else { fail("usage: ax menu <pid> <bar item> <item>") }
    guard let bar = attr(app, kAXMenuBarAttribute) else { fail("no menu bar") }
    guard let top = children(bar as! AXUIElement).first(where: { (attr($0, "AXTitle") as? String) == args[2] }), let menu = children(top).first else { fail("no menu \(args[2])") }
    guard let item = children(menu).first(where: { (attr($0, "AXTitle") as? String) == args[3] }) else { fail("no item \(args[3])") }
    out(result(AXUIElementPerformAction(item, "AXPress" as CFString)))
case "pick":
    guard args.count >= 4 else { fail("usage: ax pick <pid> <target> <item>") }
    let shown = AXUIElementPerformAction(target(app, args[2]), "AXShowMenu" as CFString)
    guard shown == .success else { out(result(shown)); exit(0) }
    // The menu hangs off the app or the window depending on the element, so both are searched.
    func find(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
        if (attr(e, kAXRoleAttribute) as? String) == "AXMenuItem", (attr(e, "AXTitle") as? String) == args[3] { return e }
        guard depth > 0 else { return nil }
        for c in children(e) { if let hit = find(c, depth - 1) { return hit } }
        return nil
    }
    for _ in 0..<20 {
        Thread.sleep(forTimeInterval: 0.1)
        for root in [app] + (window(app).map { [$0] } ?? []) {
            if let item = find(root, 14) { out(result(AXUIElementPerformAction(item, "AXPress" as CFString))); exit(0) }
        }
    }
    out(["ok": false, "code": -1])
case "keys":
    guard args.count >= 3 else { fail("usage: ax keys <pid> <key>...") }
    let codes: [String: CGKeyCode] = ["return": 36, "tab": 48, "escape": 53, "down": 125, "up": 126, "left": 123, "right": 124, "a": 0, "grave": 50]
    let flagNames: [String: CGEventFlags] = ["shift": .maskShift, "option": .maskAlternate, "command": .maskCommand, "control": .maskControl]
    // Every name is checked before the app comes to the front, so a typo can't leave it there. Modifiers prefix a key, as in option-down or command-a.
    let keys: [(code: CGKeyCode, flags: CGEventFlags)] = args.dropFirst(2).map { spec in
        var parts = spec.split(separator: "-").map(String.init)
        guard let name = parts.popLast(), let code = codes[name] else { fail("unknown key \(spec)") }
        var flags = CGEventFlags()
        for part in parts {
            guard let flag = flagNames[part] else { fail("unknown key \(spec)") }
            flags.insert(flag)
        }
        return (code, flags)
    }
    let before = NSWorkspace.shared.frontmostApplication
    AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { Thread.sleep(forTimeInterval: 0.1) }
    Thread.sleep(forTimeInterval: 0.4)
    for (code, flags) in keys {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            event.flags = flags
            event.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.25)
    }
    if let before, before.processIdentifier != pid { AXUIElementSetAttributeValue(AXUIElementCreateApplication(before.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue) }
    out(["ok": true])
case "click", "hover":
    guard args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) else { fail("usage: ax click <pid> <x> <y> [modifier]...  or  ax hover <pid> <x> <y>") }
    let flagNames: [String: CGEventFlags] = ["shift": .maskShift, "option": .maskAlternate, "command": .maskCommand, "control": .maskControl]
    var flags = CGEventFlags()
    for name in args.dropFirst(4) {
        guard let flag = flagNames[name] else { fail("unknown modifier \(name)") }
        flags.insert(flag)
    }
    let before = NSWorkspace.shared.frontmostApplication
    AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { Thread.sleep(forTimeInterval: 0.1) }
    Thread.sleep(forTimeInterval: 0.4)
    // The pointer goes first and rests, so the row under it is hovered before the button goes down, as it is for a person.
    let at = CGPoint(x: x, y: y)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)?.postToPid(pid)
    Thread.sleep(forTimeInterval: 0.4)
    if args[0] == "click" {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)!
            event.flags = flags
            event.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
    if let before, before.processIdentifier != pid { AXUIElementSetAttributeValue(AXUIElementCreateApplication(before.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue) }
    out(["ok": true])
case "quit":
    out(NSRunningApplication(processIdentifier: pid)?.terminate() ?? false)
default:
    fail("unknown command \(args[0])")
}
