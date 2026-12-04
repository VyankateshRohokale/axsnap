// axsnap: read a macOS app's UI as JSON through the Accessibility API, then act on it by ref.
// No network, no screenshots, no clipboard, no subprocesses. Source-only: build it yourself.
import AppKit
import ApplicationServices
import Foundation

// MARK: - Limits

let maxDepth = 30
let maxNodes = 3000
let interactiveRoles: Set<String> = [
    "AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton",
    "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXLink", "AXComboBox",
    "AXSlider", "AXTabButton", "AXDisclosureTriangle", "AXSearchField",
]

// MARK: - Output helpers

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("axsnap: \(message)\n".utf8))
    exit(code)
}

func printJSON(_ object: Any) {
    guard let data = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
        let text = String(data: data, encoding: .utf8)
    else { fail("could not encode JSON") }
    print(text)
}

// MARK: - Accessibility helpers

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
    if let s = attribute(element, name) as? String, !s.isEmpty { return s }
    return nil
}

func children(of element: AXUIElement) -> [AXUIElement] {
    (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

func label(of element: AXUIElement) -> String? {
    stringAttribute(element, kAXTitleAttribute)
        ?? stringAttribute(element, kAXDescriptionAttribute)
        ?? stringAttribute(element, kAXPlaceholderValueAttribute)
}

func isSecure(_ element: AXUIElement) -> Bool {
    stringAttribute(element, kAXRoleAttribute) == "AXTextField"
        && stringAttribute(element, kAXSubroleAttribute) == "AXSecureTextField"
}

func requireTrust() {
    // Never prompts. Tells the user what to grant instead.
    if !AXIsProcessTrusted() {
        fail("Accessibility permission missing. Grant it to your terminal in System Settings > Privacy & Security > Accessibility, then retry.", code: 2)
    }
}

func findApp(_ query: String) -> NSRunningApplication {
    let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    let q = query.lowercased()
    if let exact = apps.first(where: { $0.localizedName?.lowercased() == q }) { return exact }
    let partial = apps.filter { ($0.localizedName ?? "").lowercased().contains(q) }
    if partial.count == 1 { return partial[0] }
    if partial.isEmpty { fail("no running app matches '\(query)'. Try: axsnap apps") }
    let names = partial.compactMap { $0.localizedName }.joined(separator: ", ")
    fail("'\(query)' is ambiguous: \(names)")
}

// MARK: - Ref cache (private to the current user)

struct RefEntry: Codable {
    let ref: String
    let path: [Int]
    let role: String
    let name: String?
}

struct RefCache: Codable {
    let pid: Int32
    let entries: [RefEntry]
}

let cacheDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".cache/axsnap", isDirectory: true)
let cacheFile = cacheDir.appendingPathComponent("last.json")

func saveCache(_ cache: RefCache) {
    try? FileManager.default.createDirectory(
        at: cacheDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard let data = try? JSONEncoder().encode(cache) else { return }
    FileManager.default.createFile(
        atPath: cacheFile.path, contents: data, attributes: [.posixPermissions: 0o600])
}

func loadCache() -> RefCache {
    guard let data = try? Data(contentsOf: cacheFile),
          let cache = try? JSONDecoder().decode(RefCache.self, from: data)
    else { fail("no snapshot yet. Run: axsnap snapshot --app <name>") }
    return cache
}

/// Walk the saved index path. Refuse to act if the element changed since the snapshot.
func resolve(_ refArg: String) -> AXUIElement {
    let want = refArg.hasPrefix("@") ? refArg : "@" + refArg
    let cache = loadCache()
    guard let entry = cache.entries.first(where: { $0.ref == want }) else {
        fail("unknown ref \(want). Take a fresh snapshot.")
    }
    var element = AXUIElementCreateApplication(cache.pid)
    for index in entry.path {
        let kids = children(of: element)
        guard index < kids.count else { fail("\(want) is stale (UI changed). Take a fresh snapshot.") }
        element = kids[index]
    }
    guard stringAttribute(element, kAXRoleAttribute) == entry.role, label(of: element) == entry.name else {
        fail("\(want) is stale (UI changed). Take a fresh snapshot.")
    }
    return element
}

// MARK: - Commands

func cmdApps() {
    let apps = NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular }
        .map { ["name": $0.localizedName ?? "?", "pid": Int($0.processIdentifier)] as [String: Any] }
    printJSON(apps)
}

func cmdSnapshot(app query: String, interactiveOnly: Bool, includeMenus: Bool) {
    requireTrust()
    let app = findApp(query)
    let root = AXUIElementCreateApplication(app.processIdentifier)
    var entries: [RefEntry] = []
    var nodes: [[String: Any]] = []
    var visited = 0

    func walk(_ element: AXUIElement, path: [Int], depth: Int) {
        guard depth <= maxDepth, visited < maxNodes else { return }
        visited += 1
        let role = stringAttribute(element, kAXRoleAttribute) ?? "AXUnknown"
        if role == "AXMenuBar" && !includeMenus { return }
        let name = label(of: element)
        if !interactiveOnly || interactiveRoles.contains(role) {
            let ref = "@e\(entries.count + 1)"
            if interactiveRoles.contains(role) { entries.append(RefEntry(ref: ref, path: path, role: role, name: name)) }
            var node: [String: Any] = ["role": role]
            if interactiveRoles.contains(role) { node["ref"] = ref }
            if let name { node["name"] = name }
            if isSecure(element) {
                node["value"] = "[redacted]"
            } else if let v = attribute(element, kAXValueAttribute) as? String, !v.isEmpty {
                node["value"] = String(v.prefix(500))
            }
            if (attribute(element, kAXEnabledAttribute) as? Bool) == false { node["enabled"] = false }
            nodes.append(node)
        }
        for (i, child) in children(of: element).enumerated() {
            walk(child, path: path + [i], depth: depth + 1)
        }
    }
    walk(root, path: [], depth: 0)
    saveCache(RefCache(pid: app.processIdentifier, entries: entries))
    printJSON(["app": app.localizedName ?? query, "truncated": visited >= maxNodes, "elements": nodes] as [String: Any])
}

func cmdClick(ref: String) {
    requireTrust()
    let element = resolve(ref)
    let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
    guard result == .success else { fail("press failed (AX error \(result.rawValue))") }
    print("ok")
}

func cmdType(ref: String, text: String) {
    requireTrust()
    let element = resolve(ref)
    if isSecure(element) { fail("refusing to write into a secure (password) field") }
    let role = stringAttribute(element, kAXRoleAttribute) ?? ""
    guard ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) else {
        fail("\(ref) is a \(role), not a text field")
    }
    let result = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString)
    guard result == .success else { fail("set value failed (AX error \(result.rawValue))") }
    print("ok")
}

func usage() -> Never {
    print("""
    axsnap: read a macOS app's UI as JSON, act on it by ref.

      axsnap status                         show whether Accessibility permission is granted
      axsnap apps                           list running apps
      axsnap snapshot --app NAME [-i]       print the UI tree (-i: only interactive; --menus: include menu bar)
      axsnap click @e3                      press an element from the last snapshot
      axsnap type @e2 "text"                set a text field's value (never password fields)
    """)
    exit(0)
}

// MARK: - Entry

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { usage() }

switch command {
case "status":
    printJSON(["accessibility_trusted": AXIsProcessTrusted()])
case "apps":
    cmdApps()
case "snapshot":
    guard let i = args.firstIndex(of: "--app"), i + 1 < args.count else { fail("usage: axsnap snapshot --app NAME [-i] [--menus]") }
    cmdSnapshot(app: args[i + 1], interactiveOnly: args.contains("-i"), includeMenus: args.contains("--menus"))
case "click":
    guard args.count == 2 else { fail("usage: axsnap click @eN") }
    cmdClick(ref: args[1])
case "type":
    guard args.count == 3 else { fail("usage: axsnap type @eN \"text\"") }
    cmdType(ref: args[1], text: args[2])
default:
    usage()
}
