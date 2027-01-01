// Drives a running app through its accessibility tree, by exact pid. shots.mjs compiles this into apple/build/ax.
// Apart from `keys`, `drag`, `click`, `hover` and `park`, it sends no key or mouse event and never activates the app, so the app can stay in the background.
//
//   ax tree  <pid>                          every node under the first standard window, depth first, as JSON
//   ax act   <pid> <target> [action]        perform an action (default AXPress). A name the app gave an action works too
//   ax get   <pid> <target> <attr>          one attribute's value as a string, or null
//   ax set   <pid> <target> <attr> <json>   set an attribute: a string, number, boolean or a [x, y] / [w, h] pair
//   ax type  <pid> <text>                   append text to the focused element's value
//   ax menu  <pid> <bar item> <item>        press an item in the app's menu bar
//   ax pick  <pid> <target> <item>          open the target's context menu (AXShowMenu) and press the item
//   ax keys  <pid> <key>...                 the one command that takes the focus: activate the app, send the keys to it, give the focus back.
//                                           A key written press:<target> presses that button instead, because a menu opened before the app comes to the front may close
//                                           keys: return tab escape up down left right home end f a grave 1 to 4, each with optional modifiers in front, as in shift-up, cmd-a or option-down
//   ax drag  <pid> <x1> <y1> <x2> <y2>      the other command that takes the focus: press at the first screen point, drag to the second and let go
//   ax click <pid> <x> <y> [modifier]...    takes the focus like keys: move the real pointer to the screen point, then press and release the left button with the modifiers held
//   ax hover <pid> <x> <y>                  the same, with the pointer left resting on the point and no button pressed
//   ax quit  <pid>                          ask the app to quit, as the Dock would
//   ax front                                the pid of the frontmost app
//   ax park                                 move the real pointer to the main display's bottom right corner, away from the app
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
// A hover leaves the real pointer resting where the next app's window opens, so each launch parks it in the main display's bottom right corner first.
if args.first == "park" {
    let screen = CGDisplayBounds(CGMainDisplayID())
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: screen.maxX - 40, y: screen.maxY - 40), mouseButton: .left)?.post(tap: .cghidEventTap)
    out(true); exit(0)
}
if args.first == "front" { out(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0); exit(0) }
guard args.count >= 2, let pid = pid_t(args[1]) else { fail("usage: ax <command> <pid> ...") }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)

func result(_ error: AXError) -> Any { ["ok": error == .success, "code": error.rawValue] }

// Asks until the app is in front, since one request right after a pointer event can go unanswered. Accessibility is read because NSWorkspace only updates on a run loop.
func bringForward(_ app: AXUIElement) {
    AXUIElementSetMessagingTimeout(app, 1)
    for _ in 0..<4 {
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.1)
            if attr(app, kAXFrontmostAttribute) as? Bool == true { Thread.sleep(forTimeInterval: 0.4); return }
        }
    }
}

// Puts another app in front again: the one that was in front, then Finder, then hides and shows the app, until it is behind. Answers the app it handed to, or nil when the app is still in front.
// Finder stands in when the app was already in front, which is how an earlier hand back that missed leaves it, or when the app that was in front won't come forward.
func giveBack(_ before: NSRunningApplication?) -> String? {
    let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
    var seen = Set<pid_t>([pid])
    for other in [before, finder].compactMap({ $0 }) where seen.insert(other.processIdentifier).inserted {
        for _ in 0..<2 {
            bringForward(AXUIElementCreateApplication(other.processIdentifier))
            if attr(app, kAXFrontmostAttribute) as? Bool != true { return other.bundleIdentifier ?? other.localizedName ?? "pid \(other.processIdentifier)" }
        }
    }
    // On the runner Finder can ignore both, and a hidden app can't stay active, as the drag found.
    if let me = NSRunningApplication(processIdentifier: pid), me.hide() {
        for _ in 0..<20 where !me.isHidden { Thread.sleep(forTimeInterval: 0.1) }
        me.unhide()
        if attr(app, kAXFrontmostAttribute) as? Bool != true { return "hid" }
    }
    return nil
}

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
case "get":
    // Read on demand and kept out of the tree, which walks every node many times a run.
    guard args.count >= 4 else { fail("usage: ax get <pid> <target> <attr>") }
    out(attr(target(app, args[2]), args[3]).map { "\($0)" } as Any? ?? NSNull())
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
    let before = NSWorkspace.shared.frontmostApplication
    let set = AXUIElementSetAttributeValue(target(app, args[2]), args[3] as CFString, value)
    // Focusing a text box or setting its text can bring the app to the front a moment later, so the app that was in front gets it back.
    if before?.processIdentifier != pid, ["AXFocused", "AXValue"].contains(args[3]) {
        for _ in 0..<15 where attr(app, kAXFrontmostAttribute) as? Bool != true { Thread.sleep(forTimeInterval: 0.1) }
        if attr(app, kAXFrontmostAttribute) as? Bool == true { _ = giveBack(before) }
    }
    out(result(set))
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
    let codes: [String: CGKeyCode] = ["return": 36, "tab": 48, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "f": 3, "a": 0, "grave": 50, "1": 18, "2": 19, "3": 20, "4": 21]
    let flagNames: [String: CGEventFlags] = ["shift": .maskShift, "cmd": .maskCommand, "command": .maskCommand, "alt": .maskAlternate, "option": .maskAlternate, "control": .maskControl]
    // Every name is checked before the app comes to the front, so a typo can't leave it there.
    let keys: [(code: CGKeyCode, flags: CGEventFlags, button: AXUIElement?)] = args.dropFirst(2).map { spec in
        if spec.hasPrefix("press:") { return (0, [], target(app, String(spec.dropFirst(6)))) }
        var parts = spec.split(separator: "-").map(String.init)
        guard let name = parts.popLast(), let code = codes[name] else { fail("unknown key \(spec)") }
        var flags = CGEventFlags()
        for part in parts {
            guard let flag = flagNames[part] else { fail("unknown key \(spec)") }
            flags.insert(flag)
        }
        return (code, flags, nil)
    }
    let before = NSWorkspace.shared.frontmostApplication
    bringForward(app)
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
    out(["ok": true, "back": giveBack(before) as Any? ?? false])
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
    if args.count > 6 {
        mouse(.mouseMoved, x1 - 60, y1 + 60)
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.15)
        mouse(.mouseMoved, x1, y1)
        Thread.sleep(forTimeInterval: 0.3)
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
case "wheel":
    guard args.count >= 6, let x = Double(args[2]), let y = Double(args[3]), let lines = Int32(args[4]), let ticks = Int(args[5]) else { fail("usage: ax wheel <pid> <x> <y> <lines> <ticks>") }
    let before = NSWorkspace.shared.frontmostApplication
    bringForward(app)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.3)
    for _ in 0..<ticks { CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: 0.03) }
    Thread.sleep(forTimeInterval: 0.5)
    out(["ok": true, "back": giveBack(before) as Any? ?? false])
case "click", "hover":
    guard args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) else { fail("usage: ax click <pid> <x> <y> [modifier]...  or  ax hover <pid> <x> <y>") }
    let flagNames: [String: CGEventFlags] = ["shift": .maskShift, "option": .maskAlternate, "command": .maskCommand, "control": .maskControl]
    var flags = CGEventFlags()
    for name in args.dropFirst(4) {
        guard let flag = flagNames[name] else { fail("unknown modifier \(name)") }
        flags.insert(flag)
    }
    let before = NSWorkspace.shared.frontmostApplication
    let held = CGEventSource.flagsState(.hidSystemState)
    bringForward(app)
    // The pointer goes first and rests, so the row under it is hovered before the button goes down, as it is for a person.
    let at = CGPoint(x: x, y: y)
    // An event posted to a pid names no window, so AppKit finds no view for it. The pointer is the real one, posted where a mouse's own events go.
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.4)
    if args[0] == "click" {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)!
            event.flags = flags
            event.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.05)
        }
        // A pointer event posted with modifiers leaves them held for the whole session, and a new event copies them, so one set back to the ones held before lets them go.
        if !flags.isEmpty, let release = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left) {
            release.flags = held.subtracting(flags)
            release.post(tap: .cghidEventTap)
        }
    }
    out(["ok": true, "back": giveBack(before) as Any? ?? false])
case "quit":
    out(NSRunningApplication(processIdentifier: pid)?.terminate() ?? false)
default:
    fail("unknown command \(args[0])")
}
