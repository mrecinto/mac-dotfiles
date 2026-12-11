import AppKit
import CoreGraphics
import Foundation

struct VisibilityState {
    var hidden = false
    var clearSince: TimeInterval?

    mutating func update(distance: CGFloat, menuOpen: Bool, now: TimeInterval) {
        // A popup alone must never hide the bar. Only entering the top edge can.
        if !hidden {
            if distance >= 0 && distance <= 1 { hidden = true }
            clearSince = nil
        } else if distance <= 40 || menuOpen {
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
    var state = VisibilityState()
    state.update(distance: 20, menuOpen: false, now: 0)
    precondition(!state.hidden, "SketchyBar must remain clickable")
    state.update(distance: 200, menuOpen: true, now: 1)
    precondition(!state.hidden, "Unrelated popups must not hide SketchyBar")
    state.update(distance: 0, menuOpen: false, now: 2)
    precondition(state.hidden, "The top edge must reveal native menus")
    state.update(distance: 200, menuOpen: true, now: 3)
    precondition(state.hidden, "An open native menu must stay usable")
    state.update(distance: 200, menuOpen: false, now: 4)
    state.update(distance: 200, menuOpen: false, now: 4.4)
    precondition(!state.hidden, "The bar must return after menu dismissal")
    let displays = [BarDisplay(arrangementID: 1, displayID: 10, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080)),
                    BarDisplay(arrangementID: 2, displayID: 20, frame: CGRect(x: 1920, y: -200, width: 1440, height: 900))]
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
            "The full top edge, including status icons, must hide the bar")
    }
    precondition(displays[0].distanceFromTop(CGPoint(x: 1920, y: 0)) == .infinity,
        "The next monitor must not trigger this bar")
    precondition(displays[1].distanceFromTop(CGPoint(x: 3359, y: -200)) == 0,
        "Offset monitors must include their right edge")
    var first = VisibilityState()
    var second = VisibilityState()
    first.update(distance: 0, menuOpen: false, now: 0)
    second.update(distance: .infinity, menuOpen: false, now: 0)
    precondition(first.hidden && !second.hidden, "Screen state must be independent")
    first.update(distance: .infinity, menuOpen: false, now: 1)
    second.update(distance: 0, menuOpen: false, now: 1)
    first.update(distance: .infinity, menuOpen: false, now: 1.4)
    precondition(!first.hidden && second.hidden, "Moving screens must restore the old bar")
    let returning = returnArguments(displays: displays, hidden: [20], offset: -40, frames: 9)
    precondition(Array(returning.prefix(5)) == ["--bar", "y_offset=-40", "--bar", "hidden=off", "display=1"],
        "Returning bars must be positioned offscreen before unhiding")
    precondition(!returning.contains("--update"), "Returning must not force all status scripts")
    let repaintTargets = returning.indices.compactMap { index -> String? in
        guard returning[index] == "--set", index + 3 < returning.count else { return nil }
        precondition(returning[index + 2] == "drawing=off" && returning[index + 3] == "drawing=on",
            "Every workspace must be invalidated without an intermediate frame")
        return returning[index + 1]
    }
    precondition(repaintTargets == (1...10).map({ "space.\($0)" }) + ["special"],
        "Repaint must target all workspace names explicitly, without regex dialect assumptions")
    precondition(Array(returning.suffix(2)) == ["--trigger", "bar_revealed"],
        "Returning must refresh workspace state without blocking the slide")
    var quickReturn = VisibilityState()
    quickReturn.update(distance: 0, menuOpen: false, now: 0)
    quickReturn.update(distance: 100, menuOpen: false, now: 1)
    quickReturn.update(distance: 100, menuOpen: false, now: 1.1)
    precondition(quickReturn.hidden, "Keep the brief dismissal grace period")
    quickReturn.update(distance: 100, menuOpen: false, now: 1.16)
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

// WindowServer and SketchyBar frames use top-left screen coordinates. Use the
// bar's reported frame for hit testing so its entire width shares one geometry.
func nativeMenuBounds() -> [CGRect] {
    guard let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
    ) as? [[String: Any]] else { return [] }
    return windows.compactMap { window in
        let layer = window[kCGWindowLayer as String] as? Int ?? 0
        let owner = window[kCGWindowOwnerName as String] as? String ?? ""
        guard layer == Int(CGWindowLevelForKey(.popUpMenuWindow)),
              owner.lowercased() != "sketchybar",
              let bounds = window[kCGWindowBounds as String] as? [String: Any]
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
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
    // One IPC request positions, unhides, repaints, and starts the animation.
    // Use explicit names: SketchyBar's basic regex parser does not support
    // extended grouping/alternation. Invalidate every workspace window even
    // when its current model values already match the new workspace state.
    var arguments = ["--bar", "y_offset=\(offset)"] + visibility
    for name in (1...10).map({ "space.\($0)" }) + ["special"] {
        arguments += ["--set", name, "drawing=off", "drawing=on"]
    }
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
    let id: CGWindowID
    let frame: CGRect

    init?(_ window: [String: Any]) {
        guard let id = window[kCGWindowNumber as String] as? CGWindowID,
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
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
func dropWindow(_ id: CGWindowID, at point: CGPoint, on display: BarDisplay) {
    guard !aerospacePath.isEmpty else { return }
    workspaceDropQueue.async {
        for workspace in 1...10 {
            guard let data = runBar(["--query", "space.\(workspace)"], captureOutput: true),
                  let item = try? JSONDecoder().decode(WorkspaceItem.self, from: data),
                  item.bounds["display-\(display.arrangementID)"]?.contains(point) == true
            else { continue }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: aerospacePath)
            process.arguments = ["move-node-to-workspace", "--focus-follows-window",
                                 "--window-id", String(id), String(workspace)]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    runBar(["--trigger", "workspace_window_dropped"])
                }
            } catch { fputs("menu-bridge: \(error)\n", stderr) }
            return
        }
    }
}

struct WorkspaceDrag {
    let window: DragWindow
    let offset: CGVector
    var moved = false
}

var leftButtonWasDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
var lastDragPoint: CGPoint?
var workspaceDrag: WorkspaceDrag?

func updateWorkspaceDrag(at point: CGPoint) {
    // The session can report event counter changes after the physical release.
    let leftButtonDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
    defer { leftButtonWasDown = leftButtonDown }
    if leftButtonDown && !leftButtonWasDown {
        workspaceDrag = nil
        lastDragPoint = point
        // A click on the bar itself must never select a window beneath it.
        if !displays.contains(where: { $0.distanceFromTop(point) < 36 }),
           let window = DragWindow.at(point) {
            let offset = CGVector(dx: point.x - window.frame.minX, dy: point.y - window.frame.minY)
            workspaceDrag = WorkspaceDrag(window: window, offset: offset)
        }
        return
    }
    guard var candidate = workspaceDrag else { return }
    if !candidate.moved && point != lastDragPoint {
        lastDragPoint = point
        candidate.moved = candidate.window.moved(withPointerOffset: candidate.offset, to: point)
        workspaceDrag = candidate
    }
    if !leftButtonDown {
        workspaceDrag = nil
        if candidate.moved, let display = displays.first(where: {
            $0.distanceFromTop(point) < 36 && !appliedHidden.contains($0.displayID)
        }) {
            dropWindow(candidate.window.id, at: point, on: display)
        }
    }
}

// Poll WindowServer event counters: global AppKit monitors can miss clicks
// when this command-line helper has no NSApplication event loop.
let clickTypes: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
func clickCounts() -> [UInt32] {
    clickTypes.map { CGEventSource.counterForEventType(.combinedSessionState, eventType: $0) }
}
var previousClickCounts = clickCounts()
func dismissPopupAfterOutsideClick() {
    let counts = clickCounts()
    defer { previousClickCounts = counts }
    guard counts != previousClickCounts,
          let point = CGEvent(source: nil)?.location,
          let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
          ) as? [[String: Any]] else { return }
    let insideBar = windows.contains { window in
        guard (window[kCGWindowOwnerName as String] as? String)?.lowercased() == "sketchybar",
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
        return rect.contains(point)
    }
    if !insideBar { runBar(["--set", "special", "popup.drawing=off"]) }
}

var displays = queryDisplays() ?? []
fputs("menu-bridge: connected to \(displays.count) displays\n", stderr)
var states: [CGDirectDisplayID: VisibilityState] = [:]
// SketchyBar animation durations are 60 Hz frame counts. Keep the bar alive
// throughout the slide; changing display/hidden before it finishes cuts it off.
let slideFrames = 12
let returnFrames = 9
let slideDuration = Double(slideFrames) / 60
let slideOffset = -40 // Clear the configured 36-point bar, including its edge.
var appliedHidden: Set<CGDirectDisplayID> = []
var pendingHide: (displays: Set<CGDirectDisplayID>, deadline: TimeInterval)?
var nextDisplayRetry = ProcessInfo.processInfo.systemUptime + 2
var cachedMenuBounds: [CGRect] = []
var nextMenuCheck: TimeInterval = 0
restoreBars()
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
timer.setEventHandler {
    guard let mouse = CGEvent(source: nil)?.location else { return }
    updateWorkspaceDrag(at: mouse)
    dismissPopupAfterOutsideClick()
    let now = ProcessInfo.processInfo.systemUptime
    // Display notifications handle topology changes. Retry only if startup or
    // wake found no displays; avoid periodic IPC in the pointer tracking path.
    if displays.isEmpty && now >= nextDisplayRetry {
        displays = queryDisplays() ?? []
        nextDisplayRetry = now + 2
    }
    // Inside the top strip, a hidden bar stays hidden regardless of menu state.
    // Scan WindowServer only when the cursor leaves and dismissal is possible.
    let needsMenuCheck = displays.contains { display in
        guard states[display.displayID]?.hidden == true else { return false }
        return display.distanceFromTop(mouse) > 40
    }
    if needsMenuCheck {
        if now >= nextMenuCheck {
            cachedMenuBounds = nativeMenuBounds()
            nextMenuCheck = now + 0.05
        }
    } else {
        cachedMenuBounds = []
        nextMenuCheck = 0
    }
    let menuBounds = cachedMenuBounds
    for display in displays {
        let bounds = display.frame
        let distance = display.distanceFromTop(mouse)
        let menuOpen = menuBounds.contains { menu in
            bounds.contains(CGPoint(x: menu.minX + 1, y: menu.minY + 1))
        }
        var state = states[display.displayID] ?? VisibilityState()
        // Keep the numbered targets visible if a window reaches the top edge.
        if workspaceDrag?.moved != true || state.hidden {
            state.update(distance: distance, menuOpen: menuOpen, now: now)
        }
        states[display.displayID] = state
    }
    let hidden = Set(displays.filter { states[$0.displayID]?.hidden == true }.map { $0.displayID })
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
            guard runBar(["--set", "special", "popup.drawing=off",
                          "--animate", "sin", String(slideFrames), "--bar", "y_offset=\(slideOffset)"]) != nil else { return }
            pendingHide = (hidden, ProcessInfo.processInfo.systemUptime + slideDuration)
        } else {
            if runBar(returnArguments(displays: displays, hidden: hidden,
                                      offset: slideOffset, frames: returnFrames)) != nil {
                appliedHidden = hidden
            }
        }
    }
}
timer.resume()

let resetVisibility: (Notification) -> Void = { _ in
    workspaceDrag = nil
    states.removeAll()
    pendingHide = nil
    appliedHidden = []
    cachedMenuBounds = []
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

// Restore the bar when this helper is stopped or replaced on config reload.
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler { restoreBars(); exit(0) }
    source.resume()
    signalSources.append(source)
}
RunLoop.main.run()
