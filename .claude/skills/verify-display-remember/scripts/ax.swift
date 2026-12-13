// Drives one process through the macOS Accessibility API. Run it through `verify ui`.
import AppKit
import ApplicationServices

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func text(_ element: AXUIElement, _ name: String) -> String {
    switch attribute(element, name) {
    case let string as String: return string
    case let number as NSNumber: return number.stringValue
    default: return ""
    }
}

struct Node {
    let element: AXUIElement
    let depth: Int
    var role: String { text(element, kAXRoleAttribute) }
    var value: String { text(element, kAXValueAttribute) }
    var enabled: Bool { (attribute(element, kAXEnabledAttribute) as? Bool) ?? true }
    var names: [String] {
        var result = [text(element, kAXTitleAttribute), text(element, kAXDescriptionAttribute)]
        if let label = attribute(element, kAXTitleUIElementAttribute) {
            result.append(text(label as! AXUIElement, kAXValueAttribute))
        }
        if role == kAXStaticTextRole { result.append(value) }
        // The title bar buttons have no title, only a subrole such as AXCloseButton.
        if role == kAXButtonRole { result.append(text(element, kAXSubroleAttribute)) }
        return result.filter { !$0.isEmpty }
    }
    var line: String {
        var parts = [role, names.first.map { "\"\($0)\"" } ?? "-"]
        if role != kAXStaticTextRole, !value.isEmpty { parts.append("value=\"\(value)\"") }
        if !enabled { parts.append("disabled") }
        return String(repeating: "  ", count: depth) + parts.joined(separator: " ")
    }
}

func walk(_ element: AXUIElement, depth: Int = 0, into nodes: inout [Node]) {
    nodes.append(Node(element: element, depth: depth))
    guard depth < 40 else { return }
    for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        walk(child, depth: depth + 1, into: &nodes)
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
var scope: String?
if arguments.count >= 3, arguments[1] == "-w" {
    scope = arguments[2]
    arguments.removeSubrange(1...2)
}
if arguments == ["trusted"] {
    print("accessibility=\(AXIsProcessTrusted()) screen-recording=\(CGPreflightScreenCaptureAccess())")
    exit(AXIsProcessTrusted() ? 0 : 1)
}
guard arguments.count >= 2, let pid = pid_t(arguments[0]) else { fail("usage: ax PID COMMAND [ARGS]", 2) }
let command = arguments[1]
let rest = Array(arguments.dropFirst(2))

if command == "policy" {
    guard let running = NSRunningApplication(processIdentifier: pid) else { fail("no app with pid \(pid)") }
    print(running.activationPolicy == .regular ? "regular" : "accessory")
    exit(0)
}
if command == "hide" || command == "activate" {
    guard let running = NSRunningApplication(processIdentifier: pid) else { fail("no app with pid \(pid)") }
    _ = command == "hide" ? running.hide() : running.activate(options: [.activateAllWindows])
    exit(0)
}
if command == "windows" {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in list where window[kCGWindowOwnerPID as String] as? pid_t == pid && window[kCGWindowLayer as String] as? Int == 0 {
        print(window[kCGWindowNumber as String] as? Int ?? 0, window[kCGWindowName as String] as? String ?? "")
    }
    exit(0)
}

guard AXIsProcessTrusted() else { fail("Accessibility permission is missing. Run `verify doctor`.", 3) }
let application = AXUIElementCreateApplication(pid)

func snapshot() -> [Node] {
    var nodes: [Node] = []
    for window in attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
        where scope == nil || scope == text(window, kAXTitleAttribute) { walk(window, into: &nodes) }
    if scope == nil || scope == "menu", let extras = attribute(application, "AXExtrasMenuBar") { walk(extras as! AXUIElement, into: &nodes) }
    return nodes
}

let hiddenMenuBar = "The menu bar is hidden, probably because an app is full screen. Leave full screen and retry."

func find(_ role: String, _ name: String, timeout: TimeInterval = 10) -> Node {
    let deadline = Date().addingTimeInterval(timeout)
    var last = "not found"
    repeat {
        let matches = snapshot().filter { $0.role == role && $0.names.contains(name) }
        if matches.count == 1, matches[0].enabled { return matches[0] }
        last = matches.isEmpty ? "not found" : matches.count > 1 ? "ambiguous (\(matches.count) matches)" : "disabled"
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    if scope == "menu", attribute(application, "AXExtrasMenuBar") == nil { fail(hiddenMenuBar, 4) }
    fail("\(role) \"\(name)\": \(last)")
}

func press(_ node: Node) {
    let result = AXUIElementPerformAction(node.element, kAXPressAction as CFString)
    // A press that opens a menu can time out while the menu is already showing.
    if result == .success || result == .cannotComplete { return }
    // Dismissing an alert destroys its button before the press returns, which reports an error.
    Thread.sleep(forTimeInterval: 0.5)
    guard node.role.isEmpty else { fail("press failed: AXError \(result.rawValue)") }
}

switch (command, rest.count) {
case ("menubar", 0):
    guard attribute(application, "AXExtrasMenuBar") != nil else { fail(hiddenMenuBar, 4) }
case ("tree", 0):
    snapshot().forEach { print($0.line) }
case ("press", 2):
    press(find(rest[0], rest[1]))
case ("value", 2):
    print(find(rest[0], rest[1]).value)
case ("fill", 2):
    let field = find(kAXTextFieldRole, rest[0])
    AXUIElementSetAttributeValue(field.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    let result = AXUIElementSetAttributeValue(field.element, kAXValueAttribute as CFString, rest[1] as CFString)
    guard result == .success else { fail("fill failed: AXError \(result.rawValue)") }
    AXUIElementPerformAction(field.element, kAXConfirmAction as CFString)
    guard field.value == rest[1] else { fail("field shows \"\(field.value)\"") }
case ("choose", 2):
    press(find(kAXPopUpButtonRole, rest[0]))
    press(find(kAXMenuItemRole, rest[1]))
case ("wait", 1), ("wait", 2):
    let deadline = Date().addingTimeInterval(rest.count == 2 ? Double(rest[1]) ?? 10 : 10)
    repeat {
        if let node = snapshot().first(where: { $0.role == kAXStaticTextRole && $0.value.contains(rest[0]) }) {
            print(node.value)
            exit(0)
        }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    fail("text did not appear: \(rest[0])")
default:
    fail("unknown command: \(arguments.dropFirst().joined(separator: " "))", 2)
}
