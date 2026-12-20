import AppKit
import CoreGraphics
import Foundation

let barHeight = Int(ProcessInfo.processInfo.environment["BAR_HEIGHT"] ?? "") ?? 40
let buttonHeight = barHeight - 8
let revealDistance = CGFloat(barHeight + 4)

struct VisibilityState {
    var hidden = false
    var clearSince: TimeInterval?

    mutating func update(barVisible: Bool, menuOpen: Bool, now: TimeInterval) {
        if barVisible || (hidden && menuOpen) {
            hidden = true
            clearSince = nil
        } else {
            if clearSince == nil { clearSince = now }
            if now - clearSince! >= 0.15 {
                hidden = false
                clearSince = nil
            }
        }
    }
}

if CommandLine.arguments.contains("--self-test") {
    let zen = ZenDetach(pid: 70, existing: [1, 2])
    precondition(zen.detachedID("1 70") == nil)
    precondition(zen.detachedID("2 70") == nil)
    precondition(zen.detachedID("3 71") == nil)
    precondition(zen.detachedID("") == nil)
    precondition(zen.detachedID("3 70\n") == 3)
    testWorkspaceAudio()
    testAttention()
    let compacted = compactedOrder(["3","1","2","4"], shown: ["3","2","S"])
    precondition(compacted == ["3","2","1","4"])
    precondition(compactedOrder(compacted, shown: ["3","2","1"]) == compacted)
    precondition(reportedBadge("(14) Inbox") == "14")
    precondition(reportedBadge("Unread: 144") == "99+")
    precondition(reportedBadge("0 unread") == nil)
    let dragTest = TabDrag(ids: ["1","2","3"], slots: [
        CGRect(x: 15, y: 0, width: 50, height: CGFloat(barHeight)),
        CGRect(x: 71, y: 0, width: 72, height: CGFloat(barHeight)),
        CGRect(x: 149, y: 0, width: 50, height: CGFloat(barHeight))
    ], source: 0, start: CGPoint(x: 20, y: 10))
    precondition(dragTest.target(CGPoint(x: 149, y: 12)) == 2)
    precondition(dragTest.target(CGPoint(x: 120, y: 12)) == 1)
    precondition(dragTest.target(CGPoint(x: 149, y: 44)) == 0)
    precondition(inserted(dragTest.ids, from: "1", to: "3") == ["2","3","1"])
    precondition(inserted(dragTest.ids, from: "3", to: "1") == ["3","1","2"])
    var hoverTest = SpecialHover()
    precondition(hoverTest.update(inside: true, expanded: false, now: 0) == nil)
    precondition(hoverTest.update(inside: true, expanded: false, now: 0.054) == nil)
    precondition(hoverTest.update(inside: true, expanded: false, now: 0.056) == true)
    precondition(hoverTest.update(inside: false, expanded: true, now: 1) == nil)
    precondition(hoverTest.update(inside: true, expanded: true, now: 1.1) == nil)
    precondition(hoverTest.update(inside: false, expanded: true, now: 2) == nil)
    precondition(hoverTest.update(inside: false, expanded: true, now: 2.121) == false)
    var state = VisibilityState()
    state.update(barVisible: false, menuOpen: false, now: 0)
    precondition(!state.hidden, "SketchyBar must remain clickable")
    state.update(barVisible: false, menuOpen: true, now: 1)
    precondition(!state.hidden, "Unrelated popups must not hide SketchyBar")
    state.update(barVisible: false, menuOpen: false, now: 1.9)
    precondition(!state.hidden, "Edge contact alone must leave the bar clickable")
    state.update(barVisible: true, menuOpen: false, now: 2)
    precondition(state.hidden, "The visible macOS menu bar must take priority")
    state.update(barVisible: false, menuOpen: true, now: 3)
    precondition(state.hidden, "An open native menu must stay usable")
    state.update(barVisible: false, menuOpen: false, now: 4)
    state.update(barVisible: false, menuOpen: false, now: 4.4)
    precondition(!state.hidden, "The bar must return after menu dismissal")
    let displays = [BarDisplay(arrangementID: 1, displayID: 10, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080)),
                    BarDisplay(arrangementID: 2, displayID: 20, frame: CGRect(x: 1920, y: -200, width: 1440, height: 900))]
    var menus = NativeMenus()
    menus.bars = [CGRect(x: 0, y: -30, width: 1920, height: 30)]
    precondition(!menus.visible(on: displays[0].frame))
    menus.bars[0].origin.y = -15
    precondition(menus.visible(on: displays[0].frame))
    precondition(!menus.visible(on: displays[1].frame))
    precondition(visibilityArguments(displays: displays, hidden: [10])
        == ["--bar", "hidden=off", "display=2", "y_offset=0"],
        "Revealing menus on screen 1 must keep screen 2 visible")
    precondition(visibilityArguments(displays: displays, hidden: [20])
        == ["--bar", "hidden=off", "display=1", "y_offset=0"],
        "Revealing menus on screen 2 must keep screen 1 visible")
    precondition(visibilityArguments(displays: displays, hidden: [])
        .contains("display=all"), "Dismissal must restore every display")
    precondition(visibilityArguments(displays: displays, hidden: [10, 20])
        .contains("hidden=on"), "Both screens may independently show menus")
    for x in [0.0, 1600, 1800, 1919.9] {
        precondition(displays[0].distanceFromTop(CGPoint(x: x, y: 0)) == 0,
            "The full top edge, including status icons, must detect edge contact")
    }
    precondition(displays[0].distanceFromTop(CGPoint(x: 1920, y: 0)) == .infinity,
        "The next monitor must not trigger this bar")
    precondition(displays[1].distanceFromTop(CGPoint(x: 3359, y: -200)) == 0,
        "Offset monitors must include their right edge")
    var first = VisibilityState()
    var second = VisibilityState()
    first.update(barVisible: true, menuOpen: false, now: 0)
    second.update(barVisible: false, menuOpen: false, now: 0)
    precondition(first.hidden && !second.hidden, "Screen state must be independent")
    first.update(barVisible: false, menuOpen: false, now: 1)
    second.update(barVisible: true, menuOpen: false, now: 1)
    first.update(barVisible: false, menuOpen: false, now: 1.4)
    precondition(!first.hidden && second.hidden, "Moving screens must restore the old bar")
    let returning = returnArguments(displays: displays, hidden: [20], offset: -40, frames: 9)
    precondition(Array(returning.prefix(5)) == ["--bar", "y_offset=-40", "--bar", "hidden=off", "display=1"],
        "Returning bars must be positioned offscreen before unhiding")
    precondition(!returning.contains("--update"), "Returning must not force all status scripts")
    precondition(!returning.contains("drawing=on"), "Reveal must preserve hidden empty tabs")
    precondition(Array(returning.suffix(2)) == ["--trigger", "bar_revealed"],
        "Returning must refresh workspace state without blocking the slide")
    var quickReturn = VisibilityState()
    quickReturn.update(barVisible: true, menuOpen: false, now: 0)
    quickReturn.update(barVisible: false, menuOpen: false, now: 1)
    quickReturn.update(barVisible: false, menuOpen: false, now: 1.1)
    precondition(quickReturn.hidden, "Keep the brief dismissal grace period")
    quickReturn.update(barVisible: false, menuOpen: false, now: 1.16)
    precondition(!quickReturn.hidden, "Return promptly after the grace period")
    let item = try JSONDecoder().decode(WorkspaceItem.self, from: Data("""
        {"bounding_rects":{"display-2":{"origin":[1940,-200],"size":[28,36]}}}
        """.utf8))
    precondition(item.bounds["display-2"]?.contains(CGPoint(x: 1950, y: -180)) == true)
    precondition(item.bounds["display-2"]?.contains(CGPoint(x: 1968, y: -180)) == false)
    precondition(item.bounds["display-1"] == nil)
    print("Visibility, return ordering, and workspace drop geometry checks passed")
    exit(0)
}

struct BarDisplay: Decodable {
    let arrangementID: Int
    let displayID: CGDirectDisplayID
    let frame: CGRect

    init(arrangementID: Int, displayID: CGDirectDisplayID, frame: CGRect) {
        self.arrangementID = arrangementID
        self.displayID = displayID
        self.frame = frame
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        arrangementID = try container.decode(Int.self, forKey: .arrangementID)
        displayID = try container.decode(CGDirectDisplayID.self, forKey: .displayID)
        let geometry = try container.decode(Frame.self, forKey: .frame)
        frame = CGRect(x: geometry.x, y: geometry.y, width: geometry.w, height: geometry.h)
    }

    func distanceFromTop(_ point: CGPoint) -> CGFloat {
        frame.contains(point) ? point.y - frame.minY : .infinity
    }

    private struct Frame: Decodable {
        let x: CGFloat
        let y: CGFloat
        let w: CGFloat
        let h: CGFloat
    }

    enum CodingKeys: String, CodingKey {
        case arrangementID = "arrangement-id"
        case displayID = "DirectDisplayID"
        case frame
    }
}

struct NativeMenus {
    var bars: [CGRect] = []
    var popups: [CGRect] = []

    func visible(on screen: CGRect) -> Bool {
        bars.contains { bar in
            abs(bar.minX - screen.minX) <= 1 && abs(bar.width - screen.width) <= 1 &&
            bar.minY <= screen.minY + 1 && bar.maxY >= screen.minY + bar.height / 3
        }
    }

    static func snapshot() -> NativeMenus? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        let main = Int(CGWindowLevelForKey(.mainMenuWindow))
        let popup = Int(CGWindowLevelForKey(.popUpMenuWindow))
        var result = NativeMenus()
        for window in windows {
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  layer == main || layer == popup,
                  (window[kCGWindowOwnerName as String] as? String)?.lowercased() != "sketchybar",
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !frame.isEmpty else { continue }
            if layer == main { result.bars.append(frame) }
            else { result.popups.append(frame) }
        }
        return result
    }
}

func visibilityArguments(displays: [BarDisplay], hidden: Set<CGDirectDisplayID>) -> [String] {
    let visible = displays.filter { !hidden.contains($0.displayID) }
    if visible.isEmpty && !displays.isEmpty {
        return ["--bar", "display=all", "hidden=on", "y_offset=0"]
    }
    let selection = hidden.isEmpty ? "all" : visible.map { String($0.arrangementID) }.joined(separator: ",")
    return ["--bar", "hidden=off", "display=\(selection)", "y_offset=0"]
}

func returnArguments(displays: [BarDisplay], hidden: Set<CGDirectDisplayID>,
                     offset: Int, frames: Int) -> [String] {
    var visibility = visibilityArguments(displays: displays, hidden: hidden)
    visibility.removeLast() // Keep the offscreen offset until the slide begins.
    let arguments = ["--bar", "y_offset=\(offset)"] + visibility
    return arguments + ["--animate", "sin", String(frames), "--bar", "y_offset=0",
                        "--trigger", "bar_revealed"]
}

let barPath = CommandLine.arguments.dropFirst().first ?? "/opt/homebrew/bin/sketchybar"
@discardableResult
func runBar(_ arguments: [String], captureOutput: Bool = false) -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: barPath)
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = captureOutput ? output : FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let completed = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in completed.signal() }
    do {
        try process.run()
        // Wake as soon as IPC completes, rather than sleeping in 10 ms steps.
        // Keep a timeout so an unresponsive bar cannot stall monitoring forever.
        guard completed.wait(timeout: .now() + .milliseconds(250)) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return captureOutput ? output.fileHandleForReading.readDataToEndOfFile() : Data()
    }
    catch { fputs("menu-bridge: \(error)\n", stderr); return nil }
}

func restoreBars() {
    runBar(["--bar", "hidden=off", "display=all", "y_offset=0"])
}

func queryDisplays() -> [BarDisplay]? {
    guard let data = runBar(["--query", "displays"], captureOutput: true),
          let displays = try? JSONDecoder().decode([BarDisplay].self, from: data),
          !displays.isEmpty else { return nil }
    return displays
}

struct DragWindow {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect

    init?(_ window: [String: Any]) {
        guard let id = window[kCGWindowNumber as String] as? CGWindowID,
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        self.pid = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
        self.id = id
        self.frame = frame
    }

    static func at(_ point: CGPoint) -> DragWindow? {
        let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] ?? []
        for window in windows where (window[kCGWindowLayer as String] as? Int) == 0 {
            if let candidate = DragWindow(window), candidate.frame.contains(point) {
                return candidate
            }
        }
        return nil
    }

    func moved(withPointerOffset offset: CGVector, to point: CGPoint) -> Bool {
        let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        guard let window = windows?.first.flatMap(DragWindow.init),
              window.id == id, window.frame.size == frame.size else { return false }
        // Moving a title bar preserves the cursor's offset inside the window.
        // Content drags and window resizing should never send a window away.
        return hypot(window.frame.minX - frame.minX, window.frame.minY - frame.minY) >= 5
            && abs(point.x - window.frame.minX - offset.dx) <= 12
            && abs(point.y - window.frame.minY - offset.dy) <= 12
    }
}

struct WorkspaceItem: Decodable {
    struct Bounds: Decodable {
        let origin: [CGFloat]
        let size: [CGFloat]

        func contains(_ point: CGPoint) -> Bool {
            guard origin.count == 2, size.count == 2 else { return false }
            return CGRect(x: origin[0], y: origin[1], width: size[0], height: size[1]).contains(point)
        }
    }

    let bounds: [String: Bounds]

    enum CodingKeys: String, CodingKey {
        case bounds = "bounding_rects"
    }
}

let aerospacePath = CommandLine.arguments.dropFirst(2).first ?? ""
let workspaceDropQueue = DispatchQueue(label: "sketchybar.workspace-drop")
let specialWorkspaces = ["W", "A", "S", "D", "I", "O"]
let tabs = WorkspaceBar()
var specialItems: [String] { tabs.letters.map { "special.\($0)" } }
struct SpecialHover {
    var entered: TimeInterval?
    var left: TimeInterval?
    var preview = false
    var suppressed = false

    mutating func update(inside: Bool, expanded: Bool, now: TimeInterval) -> Bool? {
        if !inside {
            suppressed = false
            entered = nil
            guard preview && expanded else { return nil }
            if left == nil { left = now }
            if now - left! >= 0.120 { preview = false; return false }
        } else {
            left = nil
            guard !expanded && !suppressed else { return nil }
            if entered == nil { entered = now }
            if now - entered! >= 0.055 { preview = true; return true }
        }
        return nil
    }
}

var hover = SpecialHover()
var specialBounds: [String: CGRect]?
func updateSpecialHover(_ point: CGPoint, now: TimeInterval) {
    guard !expandedForDrag, !leftButtonWasDown, !manuallyHidden else { return }
    guard !specialExpanded || hover.preview else { return }
    let display = displays.first { $0.distanceFromTop(point) < CGFloat(barHeight) && !appliedHidden.contains($0.displayID) }
    if display != nil && specialBounds == nil {
        // Query just the two endpoints after a layout change. Include the gaps
        // between buttons so moving from the star to a letter keeps the row open.
        guard let start = itemBounds("special") else { return }
        var bounds = start
        if specialExpanded, let last = specialItems.last, let end = itemBounds(last) {
            for (key, rect) in end {
                if let first = start[key] { bounds[key] = first.union(rect) }
            }
        }
        specialBounds = bounds
    }
    let inside = display.map { specialBounds?["display-\($0.arrangementID)"]?.contains(point) == true } ?? false
    if let open = hover.update(inside: inside, expanded: specialExpanded, now: now) {
        setSpecialExpanded(open)
    }
}

func itemBounds(_ name: String) -> [String: CGRect]? {
    guard let data = runBar(["--query", name], captureOutput: true),
          let item = try? JSONDecoder().decode(WorkspaceItem.self, from: data) else { return nil }
    return item.bounds.compactMapValues { b in
        guard b.origin.count == 2, b.size.count == 2 else { return nil }
        return CGRect(x: b.origin[0], y: b.origin[1], width: b.size[0], height: b.size[1])
    }
}

// Reuse the bridge's pointer samples. Measure the visible buttons only when
// their layout changes, off the main thread and never once per pointer move.
final class TabFeedback {
    private var bounds = [String: [String: CGRect]]()
    private var layout = [String]()
    private var generation = 0
    private var lastDown = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    private var lastPoint: CGPoint?
    private(set) var hovered: String?

    func clearLayout() {
        generation += 1
        layout = []
        bounds = [:]
        lastPoint = nil
    }

    func measure(_ names: [String]) {
        guard names != layout else { return }
        clearLayout()
        layout = names
        let token = generation
        DispatchQueue.global(qos: .userInitiated).async {
            var frames = [String: [String: CGRect]]()
            for name in names {
                if let rects = itemBounds(name) { frames[name] = rects }
            }
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                self.bounds = frames
                self.lastPoint = nil
            }
        }
    }

    func update(_ point: CGPoint) {
        let down = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
        let pressed = down != lastDown
        lastDown = down
        guard tabDrag == nil else { lastPoint = nil; return }
        guard pressed || lastPoint != point else { return }
        lastPoint = point
        var hit: String?
        if !manuallyHidden, let display = displays.first(where: {
            $0.distanceFromTop(point) < CGFloat(barHeight) && !appliedHidden.contains($0.displayID)
        }) {
            let key = "display-\(display.arrangementID)"
            hit = layout.first { bounds[$0]?[key]?.contains(point) == true }
        }
        if hit != hovered {
            hovered = hit
            tabs.redisplay()
        }
        guard pressed, let name = hit else { return }
        if name == "appearance" { return } // The click script handles its own animation.
        // Explicit tab feedback stays local even when system motion is reduced.
        // Compress in two frames, then overshoot slightly and settle in seven.
        // Only change the background, leaving the hit box and nearby tabs fixed.
        runBar(["--animate", "sin", "2", "--set", name, "background.height=\(buttonHeight - 3)",
                "--animate", "sin", "4", "--set", name, "background.height=\(buttonHeight + 1)",
                "--animate", "sin", "3", "--set", name, "background.height=\(buttonHeight)"])
    }
}

let feedback = TabFeedback()

let spark = Spark()
var specialPinned = false
var specialExpanded = false
// Share expansion with the bracket shortcuts without querying the bar on each press.
let expansionMarker = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Caches/aerospace-special-expanded")
try? FileManager.default.removeItem(at: expansionMarker)
var expandedForDrag = false
var finishSpecialCollapse: TimeInterval?

func setSpecialExpanded(_ expanded: Bool) {
    guard !specialPinned || expanded, expanded != specialExpanded else { return }
    var arguments: [String] = []
    let transparent = ["label.background.image.scale=0.01", "icon.color=0x00000000", "background.color=0x00000000",
                       "background.border_color=0x00000000"]
    if expanded {
        if finishSpecialCollapse == nil {
            for item in specialItems {
                arguments += ["--set", item, "drawing=on"] + transparent
            }
        }
    } else {
        arguments = ["--animate", "sin", "5"]
        for item in specialItems { arguments += ["--set", item] + transparent }
    }
    guard arguments.isEmpty || runBar(arguments) != nil else { return }
    specialExpanded = expanded
    if expanded {
        try? String(getpid()).write(to: expansionMarker, atomically: true, encoding: .utf8)
    } else {
        try? FileManager.default.removeItem(at: expansionMarker)
    }
    specialBounds = nil
    if !expanded { hover = SpecialHover(suppressed: true) }
    spark.turn(open: expanded)
    if expanded { tabs.invalidateLetters() }
    tabs.redisplay()
    if expanded {
        finishSpecialCollapse = nil
    } else {
        expandedForDrag = false
        finishSpecialCollapse = ProcessInfo.processInfo.systemUptime + 0.09
    }
}

func itemContains(_ name: String, point: CGPoint, display: BarDisplay) -> Bool {
    guard let data = runBar(["--query", name], captureOutput: true),
          let item = try? JSONDecoder().decode(WorkspaceItem.self, from: data) else { return false }
    return item.bounds["display-\(display.arrangementID)"]?.contains(point) == true
}

// Zen tears off a tab on mouse-up. Capture even offscreen windows before
// release so an existing Zen window gaining focus cannot be mistaken for it.
struct ZenDetach {
    let pid: pid_t
    let existing: Set<CGWindowID>

    static func capture(_ source: DragWindow) -> ZenDetach? {
        guard NSRunningApplication(processIdentifier: source.pid)?.bundleIdentifier == "app.zen-browser.zen",
              let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let ids = Set(windows.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        guard ids.contains(source.id) else { return nil }
        return ZenDetach(pid: source.pid, existing: ids)
    }

    func detachedID(_ focused: String) -> CGWindowID? {
        let fields = focused.split(whereSeparator: { $0.isWhitespace })
        guard fields.count == 2, pid_t(fields[1]) == pid,
              let id = CGWindowID(fields[0]), !existing.contains(id) else { return nil }
        return id
    }

    func waitForWindow() -> CGWindowID? {
        // Only run after a drop on a valid target, off the pointer tracking queue.
        for delay in [0.04, 0.06, 0.09, 0.14, 0.2, 0.3, 0.4] {
            Thread.sleep(forTimeInterval: delay)
            let query = Process(), pipe = Pipe()
            query.executableURL = URL(fileURLWithPath: aerospacePath)
            query.arguments = ["list-windows", "--focused", "--format", "%{window-id} %{app-pid}"]
            query.standardOutput = pipe
            do { try query.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            query.waitUntilExit()
            if query.terminationStatus == 0,
               let id = detachedID(String(decoding: data, as: UTF8.self)) { return id }
        }
        return nil
    }
}

func dropWindow(_ drag: WorkspaceDrag, into workspace: String) {
    guard !aerospacePath.isEmpty else { return }
    workspaceDropQueue.async {
        guard let id = drag.moved ? drag.window.id : drag.zen?.waitForWindow() else { return }
        let process = Process()
        if workspace == "space_new" {
            process.executableURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/aerospace/scripts/workspace.sh")
            process.arguments = ["drop-new", String(id)]
        } else {
            process.executableURL = URL(fileURLWithPath: aerospacePath)
            process.arguments = ["move-node-to-workspace", "--focus-follows-window",
                                 "--window-id", String(id), workspace]
        }
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                runBar(["--trigger", "workspace_window_dropped"])
            }
        } catch { fputs("menu-bridge: \(error)\n", stderr) }
    }
}

struct WorkspaceDrag {
    let window: DragWindow
    let offset: CGVector
    var moved = false
    var checkedZen = false
    var zen: ZenDetach?
    var canDrop: Bool { moved || zen != nil }
}

var leftButtonWasDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
var lastDragPoint: CGPoint?
var workspaceDrag: WorkspaceDrag?
// Keep AeroSpace's internal workspace identities intact. Only their numbered
// slots change, so reordering never reconstructs a tiling tree.
func inserted(_ order: [String], from: String, to: String) -> [String] {
    guard let i = order.firstIndex(of: from), let j = order.firstIndex(of: to) else { return order }
    var result = order
    result.insert(result.remove(at: i), at: j)
    return result
}

struct TabDrag {
    let ids: [String]
    let slots: [CGRect]
    let source: Int
    let start: CGPoint
    var destination: Int = -1
    var offset: Int?

    func target(_ point: CGPoint) -> Int {
        guard let first = slots.first, let last = slots.last,
              point.y >= first.minY, point.y < first.maxY,
              point.x >= first.minX, point.x <= last.maxX else { return source }
        var index = source
        while index + 1 < slots.count && point.x >= slots[index + 1].minX { index += 1 }
        while index > 0 && point.x <= slots[index - 1].maxX { index -= 1 }
        return index
    }

    static func begin(_ start: CGPoint) -> TabDrag? {
        guard let display = displays.first(where: { $0.distanceFromTop(start) < CGFloat(barHeight) }),
              !appliedHidden.contains(display.displayID) else { return nil }
        let ids = tabs.visibleNumbers
        guard ids.count > 1 else { return nil }
        let slots = ids.compactMap { itemBounds("space." + $0)?["display-\(display.arrangementID)"] }
        guard slots.count == ids.count, let source = slots.firstIndex(where: { $0.contains(start) }) else { return nil }
        return TabDrag(ids: ids, slots: slots, source: source, start: start)
    }

    // Opposite paddings translate a button without moving the rest of the bar.
    func shift(_ index: Int, _ dx: Int) -> [String] {
        ["--set", "space." + ids[index], "padding_left=\(3 + dx)", "padding_right=\(3 - dx)"]
    }

    mutating func preview(_ point: CGPoint) {
        let to = target(point)
        let rect = slots[source]
        let dx = Int(max(slots[0].minX - rect.minX,
                         min(point.x - start.x, slots[slots.count - 1].maxX - rect.maxX)).rounded())
        guard offset != dx || destination != to else { return }
        var args = shift(source, dx)
        if destination != to {
            let order = inserted(tabs.order, from: ids[source], to: ids[to])
            let gap = slots[1].minX - slots[0].maxX
            let step = Int((rect.width + gap).rounded())
            if destination == -1 {
                for id in ids { args += ["--set", "space." + id, "script="] }
                args += ["--set", "space." + ids[source], "background.height=\(buttonHeight + 3)", "background.border_width=2"]
            }
            for id in ids {
                args += ["--set", "space." + id, "icon=\(order.firstIndex(of: id)! + 1)"]
            }
            args += ["--animate", "sin", "7"]
            for i in ids.indices where i != source {
                let shiftBy = i > source && i <= to ? -step : i < source && i >= to ? step : 0
                args += shift(i, shiftBy)
            }
        }
        if runBar(args) != nil { offset = dx; destination = to }
    }

    func finish(_ point: CGPoint?) {
        let to = point.map(target) ?? source
        let order = inserted(tabs.order, from: ids[source], to: ids[to])
        var args = [String]()
        for i in ids.indices {
            args += shift(i, 0) + ["background.height=\(buttonHeight)", "background.border_width=1",
                "script=" + FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".config/sketchybar/plugins/space.sh").path]
        }
        tabs.commit(order, resetting: args)
    }
}

var tabDrag: TabDrag?
var tabPress: CGPoint?
func numberedTab(at point: CGPoint, on display: BarDisplay) -> String? {
    tabs.visibleNumbers.first { itemContains("space." + $0, point: point, display: display) }
}

func updateWorkspaceDrag(at point: CGPoint) {
    // The session can report event counter changes after the physical release.
    let leftButtonDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
    defer { leftButtonWasDown = leftButtonDown }
    if leftButtonDown && !leftButtonWasDown {
        tabPress = displays.contains { $0.distanceFromTop(point) < CGFloat(barHeight) } ? point : nil
        workspaceDrag = nil
        lastDragPoint = point
        // A click on the bar itself must never select a window beneath it.
        if !displays.contains(where: { $0.distanceFromTop(point) < CGFloat(barHeight) }),
           let window = DragWindow.at(point) {
            let offset = CGVector(dx: point.x - window.frame.minX, dy: point.y - window.frame.minY)
            workspaceDrag = WorkspaceDrag(window: window, offset: offset)
        }
        return
    }
    if let start = tabPress, abs(start.x - point.x) >= 5 {
        tabPress = nil
        tabDrag = TabDrag.begin(start)
    }
    if var drag = tabDrag {
        let cancel = CGEventSource.keyState(.combinedSessionState, key: 53) || tabs.visibleNumbers != drag.ids
        if cancel || !leftButtonDown {
            tabDrag = nil
            drag.finish(cancel ? nil : point)
        } else {
            drag.preview(point)
            tabDrag = drag
        }
        return
    }
    if !leftButtonDown { tabPress = nil }
    guard var candidate = workspaceDrag else { return }
    if !candidate.moved && point != lastDragPoint {
        lastDragPoint = point
        candidate.moved = candidate.window.moved(withPointerOffset: candidate.offset, to: point)
        // Snapshot during the drag, even if release is the first sample on the bar.
        if leftButtonDown && !candidate.moved && !candidate.checkedZen &&
            point.y < candidate.window.frame.minY + candidate.offset.dy - 8 {
            candidate.checkedZen = true
            candidate.zen = ZenDetach.capture(candidate.window)
        }
        workspaceDrag = candidate
    }
    let display = candidate.canDrop ? displays.first(where: {
        $0.distanceFromTop(point) < CGFloat(barHeight) && !appliedHidden.contains($0.displayID)
    }) : nil
    if leftButtonDown {
        if !specialExpanded, let display, itemContains("special", point: point, display: display) {
            setSpecialExpanded(true)
            expandedForDrag = specialExpanded
        }
        return
    }
    workspaceDrag = nil
    if let display {
        let letter = specialExpanded ? specialWorkspaces.first {
            itemContains("special.\($0)", point: point, display: display)
        } : nil
        let target = letter ?? numberedTab(at: point, on: display)
        if let target { dropWindow(candidate, into: target) }
        else if itemContains("space_new", point: point, display: display) {
            dropWindow(candidate, into: "space_new")
        }
        if letter != nil { setSpecialExpanded(false) }
    }
    if expandedForDrag { setSpecialExpanded(false) }
}

var displays = queryDisplays() ?? []
fputs("menu-bridge: connected to \(displays.count) displays\n", stderr)
var states: [CGDirectDisplayID: VisibilityState] = [:]
// SketchyBar animation durations are 60 Hz frame counts. Keep the bar alive
// throughout the slide; changing display/hidden before it finishes cuts it off.
let slideFrames = 11
let returnFrames = slideFrames
let slideDuration = Double(slideFrames) / 60
let slideOffset = -Int(revealDistance)
var manuallyHidden = false
var appliedHidden: Set<CGDirectDisplayID> = []
var pendingHide: (displays: Set<CGDirectDisplayID>, deadline: TimeInterval)?
var nextDisplayRetry = ProcessInfo.processInfo.systemUptime + 2
var nativeMenus = NativeMenus()
var probeUntil: TimeInterval = 0
var nextMenuCheck: TimeInterval = 0
// Serialize palette changes with the existing menu visibility animation.
var changingPalette = false
var palettePending = false

func changePalette() {
    palettePending = true
    guard !changingPalette, pendingHide == nil else { return }
    palettePending = false
    guard let cache = ProcessInfo.processInfo.environment["THEME_CACHE"],
          let file = try? String(contentsOfFile: cache + "/colors.sh", encoding: .utf8) else { return }
    var colors = [String: String]()
    for line in file.split(separator: "\n") {
        let pair = line.split(separator: "=", maxSplits: 1)
        if pair.count == 2 { colors[String(pair[0])] = String(pair[1]) }
    }
    guard let normal = colors["ON_BACKGROUND"], let edge = colors["SURFACE_VARIANT"],
          let background = colors["BACKGROUND"] else { return }

    changingPalette = true
    // This user-requested transition is independent of automatic menu motion.
    let frames = 14
    let animate = appliedHidden.count < displays.count
    if animate {
        runBar(["--animate", "sin", String(frames), "--bar", "y_offset=\(slideOffset)"])
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + (animate ? Double(frames + 2) / 60 : 0)) {
        var args = ["--bar", "image=\(cache)/gradient.png", "image.scale=0.5",
                    "--set", "space_new", "background.border_color=\(edge)"]
        for name in ["space_new", "clock", "volume", "network", "battery.time"] {
            args += ["--set", name, "icon.color=\(normal)", "label.color=\(normal)"]
        }
        for name in ["battery", "bluetooth"] {
            args += ["--set", name, "popup.background.color=\(background)",
                     "popup.background.border_color=\(edge)"]
        }
        runBar(args + ["--trigger", "palette_applied"])
        tabs.applyPalette(colors)
        if animate {
            runBar(["--animate", "sin", String(frames), "--bar", "y_offset=0"])
        }
        changingPalette = false
    }
}

restoreBars()
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
timer.setEventHandler {
    guard let mouse = CGEvent(source: nil)?.location else { return }
    updateWorkspaceDrag(at: mouse)
    feedback.update(mouse)
    let now = ProcessInfo.processInfo.systemUptime
    updateSpecialHover(mouse, now: now)
    spark.tick(now)
    if let deadline = finishSpecialCollapse, now >= deadline {
        runBar(specialItems.flatMap { ["--set", $0, "drawing=off"] })
        finishSpecialCollapse = nil
    }
    // Display notifications handle topology changes. Retry only if startup or
    // wake found no displays; avoid periodic IPC in the pointer tracking path.
    if displays.isEmpty && now >= nextDisplayRetry {
        displays = queryDisplays() ?? []
        nextDisplayRetry = now + 2
    }
    // A top-edge touch only arms detection. Allow a delayed macOS reveal
    // after the pointer has moved away, then stop querying while idle.
    if displays.contains(where: { $0.distanceFromTop(mouse) <= 1 }) {
        probeUntil = now + 0.65
    }
    if now < probeUntil || states.values.contains(where: { $0.hidden }) {
        if now >= nextMenuCheck {
            if let snapshot = NativeMenus.snapshot() { nativeMenus = snapshot }
            nextMenuCheck = now + (nativeMenus.bars.isEmpty ? 0.04 : 0.08)
        }
    } else {
        nativeMenus = NativeMenus()
        nextMenuCheck = 0
    }
    for display in displays {
        let bounds = display.frame
        let menuOpen = nativeMenus.popups.contains { menu in
            bounds.contains(CGPoint(x: menu.minX + 1, y: menu.minY + 1))
        }
        var state = states[display.displayID] ?? VisibilityState()
        // Keep the numbered targets visible if a window reaches the top edge.
        if (workspaceDrag?.canDrop != true && tabDrag == nil) || state.hidden {
            state.update(barVisible: nativeMenus.visible(on: bounds), menuOpen: menuOpen, now: now)
        }
        states[display.displayID] = state
    }
    let hidden = Set(displays.filter { manuallyHidden || states[$0.displayID]?.hidden == true }.map { $0.displayID })
    if palettePending && pendingHide == nil { changePalette() }
    guard !changingPalette else { return }
    if let pending = pendingHide, pending.displays != hidden {
        // Reverse an interrupted reveal without leaving the bar offscreen.
        pendingHide = nil
        runBar(visibilityArguments(displays: displays, hidden: appliedHidden))
    }
    if let pending = pendingHide {
        if now >= pending.deadline {
            if runBar(visibilityArguments(displays: displays, hidden: pending.displays)) != nil {
                appliedHidden = pending.displays
                pendingHide = nil
            }
        }
    } else if hidden != appliedHidden {
        if hidden.isSuperset(of: appliedHidden) {
            setSpecialExpanded(false)
            guard runBar(["--animate", "sin", String(slideFrames),
                          "--bar", "y_offset=\(slideOffset)"]) != nil else { return }
            pendingHide = (hidden, ProcessInfo.processInfo.systemUptime + slideDuration)
        } else {
            if runBar(returnArguments(displays: displays, hidden: hidden,
                                      offset: slideOffset, frames: returnFrames)) != nil {
                appliedHidden = hidden
                feedback.clearLayout()
                tabs.redisplay()
            }
        }
    }
}
timer.resume()

let resetVisibility: (Notification) -> Void = { _ in
    workspaceDrag = nil
    tabPress = nil
    let interrupted = tabDrag
    tabDrag = nil
    interrupted?.finish(nil)
    specialBounds = nil
    feedback.clearLayout()
    setSpecialExpanded(false)
    states.removeAll()
    pendingHide = nil
    appliedHidden = []
    nativeMenus = NativeMenus()
    probeUntil = 0
    nextMenuCheck = 0
    restoreBars()
    displays = queryDisplays() ?? []
    nextDisplayRetry = 0 // Retry after the display server settles on wake/reconfiguration.
}

let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: resetVisibility
)
let screenObserver = NotificationCenter.default.addObserver(
    forName: NSApplication.didChangeScreenParametersNotification,
    object: nil, queue: .main, using: resetVisibility
)

// Click scripts signal the helper so clicks and window drags share one state.
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT, SIGUSR1, SIGUSR2, SIGWINCH, SIGURG] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        switch sig {
        case SIGUSR2: changePalette()
        case SIGWINCH: tabs.refresh()
        case SIGURG: manuallyHidden.toggle()
        case SIGUSR1:
            // A click during a hover preview pins the already visible row.
            hover = SpecialHover()
            specialPinned.toggle()
            setSpecialExpanded(specialPinned)
            specialPinned = specialExpanded
        default: restoreBars(); exit(0)
        }
    }
    source.resume()
    signalSources.append(source)
}
tabs.refresh()
RunLoop.main.run()
