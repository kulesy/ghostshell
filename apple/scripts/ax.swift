// Drives a running app through its accessibility tree, by exact pid. shots.mjs compiles this into apple/build/ax.
// Apart from `keys` and `drag`, it sends no key or mouse event and never activates the app, so the app can stay in the background.
//
//   ax tree  <pid>                          every node under the first standard window, depth first, as JSON
//   ax act   <pid> <target> [action]        perform an action (default AXPress). A name the app gave an action works too
//   ax set   <pid> <target> <attr> <json>   set an attribute: a string, number, boolean or a [x, y] / [w, h] pair
//   ax type  <pid> <text>                   append text to the focused element's value
//   ax menu  <pid> <bar item> <item>        press an item in the app's menu bar
//   ax pick  <pid> <target> <item>          open the target's context menu (AXShowMenu) and press the item
//   ax keys  <pid> <key>...                 the one command that takes the focus: activate the app, send the keys to it, give the focus back.
//                                           A key written press:<target> presses that button instead, because a menu opened before the app comes to the front may close
//                                           keys: return tab escape up down left right home end f, each with an optional shift-, cmd- or alt- prefix
//   ax drag  <pid> <x1> <y1> <x2> <y2>      the other command that takes the focus: press at the first screen point, drag to the second and let go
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
    let standard = (((attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []) + main).filter { (attr($0, kAXSubroleAttribute) as? String) == "AXStandardWindow" }
    // Some Macs list an open Settings window after the main one, so Settings is picked by its title.
    return standard.first { (attr($0, kAXTitleAttribute) as? String) == "GhostShell Settings" } ?? standard.first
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
// NSWorkspace learns of a new front app only when the main run loop turns, which a tool that sleeps never does.
func freshFront(after seconds: Double) -> NSRunningApplication? {
    Thread.sleep(forTimeInterval: seconds)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    return NSWorkspace.shared.frontmostApplication
}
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
                 ("pos", "AXPosition"), ("size", "AXSize"), ("enabled", "AXEnabled")]
    var nodes: [[String: Any]] = []
    func walk(_ e: AXUIElement, _ path: [Int]) {
        var node: [String: Any] = ["path": path]
        for (key, name) in fields { if let v = plain(attr(e, name)) { node[key] = v } }
        if node["role"] as? String == "AXMenuItem", let key = plain(attr(e, "AXMenuItemCmdChar")) { node["key"] = key }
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
    let codes: [String: CGKeyCode] = ["return": 36, "tab": 48, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "f": 3, "1": 18, "2": 19, "3": 20, "4": 21]
    let modifiers: [String: CGEventFlags] = ["shift-": .maskShift, "cmd-": .maskCommand, "alt-": .maskAlternate]
    // Every name is checked before the app comes to the front, so a typo can't leave it there. A key can carry shift-, cmd- and alt- in front.
    let keys: [(code: CGKeyCode, flags: CGEventFlags, button: AXUIElement?)] = args.dropFirst(2).map { spec in
        if spec.hasPrefix("press:") { return (0, [], target(app, String(spec.dropFirst(6)))) }
        var name = spec
        var flags: CGEventFlags = []
        while let (prefix, flag) = modifiers.first(where: { name.hasPrefix($0.key) }) { flags.insert(flag); name = String(name.dropFirst(prefix.count)) }
        guard let code = codes[name] else { fail("unknown key \(spec)") }
        return (code, flags, nil)
    }
    let before = NSWorkspace.shared.frontmostApplication
    AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { Thread.sleep(forTimeInterval: 0.1) }
    Thread.sleep(forTimeInterval: 0.4)
    for (code, flags, button) in keys {
        if let button {
            AXUIElementPerformAction(button, "AXPress" as CFString)
            Thread.sleep(forTimeInterval: 0.8)
            continue
        }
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
case "drag":
    guard args.count >= 6, let x1 = Double(args[2]), let y1 = Double(args[3]), let x2 = Double(args[4]), let y2 = Double(args[5]) else { fail("usage: ax drag <pid> <x1> <y1> <x2> <y2>") }
    let was = NSWorkspace.shared.frontmostApplication
    let home = CGEvent(source: nil)?.location
    AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { Thread.sleep(forTimeInterval: 0.1) }
    Thread.sleep(forTimeInterval: 0.4)
    // A mouse event posted to a pid never reaches the view under it, so the drag goes through the system while the app is in front.
    func mouse(_ type: CGEventType, _ x: Double, _ y: Double) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)!
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.04)
    }
    mouse(.leftMouseDown, x1, y1)
    for step in 1...10 { mouse(.leftMouseDragged, x1 + (x2 - x1) * Double(step) / 10, y1 + (y2 - y1) * Double(step) / 10) }
    mouse(.leftMouseUp, x2, y2)
    // The cursor stays where the drag left it, over the spot where later flows open their windows, so it goes back.
    if let home { mouse(.mouseMoved, home.x, home.y) }
    // A real press makes the app active, and AXFrontmost alone hands that back only until the window server next orders windows, so the app hands it over itself.
    var gaveBack = 0
    if let was, was.processIdentifier != pid, let me = NSRunningApplication(processIdentifier: pid) {
        for _ in 0..<10 {
            guard freshFront(after: 0.3)?.processIdentifier == pid else { continue }
            gaveBack += 1
            was.activate(from: me, options: [])
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(was.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }
    // On the runner Finder ignores both hand-backs, and a hidden app can't stay active, so hiding and showing the app puts it behind.
    var hid = false
    if freshFront(after: 0.3)?.processIdentifier == pid, let me = NSRunningApplication(processIdentifier: pid) {
        hid = me.hide()
        for _ in 0..<20 where !me.isHidden { Thread.sleep(forTimeInterval: 0.1) }
        me.unhide()
    }
    out(["ok": true, "was": was?.bundleIdentifier ?? "none", "gaveBack": gaveBack, "hid": hid, "front": freshFront(after: 0.5)?.bundleIdentifier ?? "none"])
case "quit":
    out(NSRunningApplication(processIdentifier: pid)?.terminate() ?? false)
default:
    fail("unknown command \(args[0])")
}
