import AppKit
import CoreAudio

private struct Window: Decodable {
    let space: String
    let path: String?, title: String?
    let pid: Int32
    enum CodingKeys: String, CodingKey {
        case space = "workspace", path = "app-bundle-path"
        case title = "window-title", pid = "app-pid"
    }
}

private struct App: Equatable {
    let path: String
    var badge: String?
    var playing: Bool
    var alert: Bool { playing || badge != nil }
}

private let unread = try! NSRegularExpression(
    pattern: #"^(?:\(|\[)([1-9]\d*\+?)[\])]\s|\b([1-9]\d*\+?)\s+(?:unread|mentions?|notifications?|new messages?)\b|\b(?:unread(?: messages?)?|mentions?|notifications?)\s*:\s*([1-9]\d*\+?)|^(?:Slack|Discord(?: PTB| Canary)?)\s+\(([1-9]\d*\+?)\)$"#,
    options: .caseInsensitive)

func reportedBadge(_ title: String) -> String? {
    let range = NSRange(title.startIndex..., in: title)
    if let match = unread.firstMatch(in: title, range: range) {
        for i in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: i), in: title) {
                let n = String(title[r])
                return n.prefix(while: { $0.isNumber }).count > 2 ? "99+" : n
            }
        }
    }
    return ["• ", "● ", "(•)", "* "].contains(where: title.hasPrefix) ? "•" : nil
}

private extension Array where Element == App {
    mutating func mergeApp(_ app: App) {
        if let i = firstIndex(where: { $0.path == app.path }) {
            self[i].playing = self[i].playing || app.playing
            if let badge = app.badge { self[i].badge = badge }
        } else {
            append(app)
        }
    }
}

// Like the Windows helper, look for Pause and Mute in the same player panel.
// Read only button descriptions, never invoke controls or inspect page text.
private func playerTitles(_ pid: Int32) -> Set<String> {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.1)
    func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &result)
        return result
    }
    let windows = attribute(app, "AXWindows") as? [AXUIElement] ?? []
    var matches = Set<String>()
    for window in windows {
        guard let title = attribute(window, "AXTitle") as? String, !title.isEmpty else { continue }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        var remaining = 900
        var pause = Set<AXUIElement>(), mute = Set<AXUIElement>()
        func search(_ node: AXUIElement, parent: AXUIElement?, grandparent: AXUIElement?, depth: Int) -> Bool {
            guard depth < 36, remaining > 0, ProcessInfo.processInfo.systemUptime < deadline else { return false }
            remaining -= 1
            let role = attribute(node, "AXRole") as? String
            if role == "AXMenu" || role == "AXStaticText" { return false }
            if role == "AXButton" {
                let text = (attribute(node, "AXDescription") ?? attribute(node, "AXTitle")) as? String ?? ""
                let action = text.components(separatedBy: " (")[0].lowercased()
                guard action == "pause" || action == "mute" else { return false }
                for panel in [parent, grandparent].compactMap({ $0 }) {
                    if action == "pause" { pause.insert(panel) } else { mute.insert(panel) }
                    if pause.contains(panel) && mute.contains(panel) { return true }
                }
                return false
            }
            let children = attribute(node, "AXChildren") as? [AXUIElement] ?? []
            return children.contains { search($0, parent: node, grandparent: parent, depth: depth + 1) }
        }
        if search(window, parent: nil, grandparent: nil, depth: 0) { matches.insert(title) }
    }
    return matches
}

// Resolve helper processes before deciding which apps need window matching.
private func outputWindows(_ windows: [Window], audio: Set<Int32>) -> [Int32: [Window]] {
    let helpers = audio.subtracting(windows.map(\.pid)).compactMap {
        NSRunningApplication(processIdentifier: $0)?.bundleURL?.path
    }
    return Dictionary(grouping: windows.filter { window in
        if audio.contains(window.pid) { return true }
        guard let path = window.path else { return false }
        return helpers.contains { $0 == path || $0.hasPrefix(path + "/") }
    }, by: \.pid)
}

private func workspaceApps(_ windows: [Window], output: [Int32: [Window]],
                           players: [Int32: Set<String>] = [:]) -> [String: [App]] {
    var groups = [String: [App]]()
    // A missed or pending AX scan must never light every window of a shared PID.
    let playingSpaces = output.mapValues { candidates -> Set<String> in
        let spaces = Set(candidates.map(\.space))
        guard spaces.count > 1 else { return spaces }
        guard let pid = candidates.first?.pid, let titles = players[pid] else { return [] }
        var matched = Set<String>()
        for title in titles {
            let hits = Set(candidates.filter { $0.title == title }.map(\.space))
            if hits.count == 1 { matched.formUnion(hits) }
        }
        return matched
    }
    for window in windows {
        guard let path = window.path ?? NSRunningApplication(processIdentifier: window.pid)?.bundleURL?.path else { continue }
        let playing = playingSpaces[window.pid]?.contains(window.space) == true
        groups[window.space, default: []].mergeApp(App(path: path,
            badge: reportedBadge(window.title ?? ""), playing: playing))
    }
    return groups
}

func testWorkspaceAudio() {
    let windows = ["3", "I", "S", "S"].map { Window(space: $0, path: "Browser.app", title: $0, pid: 1) }
        + [Window(space: "W", path: "Music.app", title: nil, pid: 2),
           Window(space: "D", path: "Browser.app", title: nil, pid: 3)]
    let both = outputWindows(windows, audio: [1, 2])
    let active = workspaceApps(windows, output: both)
    precondition(active["W"]?.first?.playing == true)
    for id in ["3", "I", "S"] {
        precondition(active[id]?.count == 1 && active[id]?.first?.playing == false)
    }
    for audio: Set<Int32> in [[1], [1, 2], [1]] {
        let playing = workspaceApps(windows, output: outputWindows(windows, audio: audio), players: [1: ["3"]])
        precondition(playing["3"]?.first?.playing == true)
        precondition(playing["W"]?.first?.playing == audio.contains(2))
        precondition(playing["I"]?.first?.playing == false && playing["S"]?.first?.playing == false)
    }
    let matched = workspaceApps(windows, output: both, players: [1: ["3", "S"]])
    precondition(matched["I"]?.first?.playing == false)
    for id in ["3", "S", "W"] { precondition(matched[id]?.first?.playing == true) }
    precondition(active["D"]?.first?.playing == false)
    precondition(workspaceApps(windows, output: [:]).values.joined().allSatisfy { !$0.playing })
}

// Observe output changes without recording audio or polling individual players.
private final class Playback {
    private var watched = Set<AudioObjectID>()
    private lazy var changed: AudioObjectPropertyListenerBlock = { _, _ in tabs.refresh() }

    func active() -> Set<Int32> {
        guard #available(macOS 14.2, *) else { return [] }
        let system = AudioObjectID(kAudioObjectSystemObject)
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                       mElement: kAudioObjectPropertyElementMain)
        }
        func values(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> [UInt32] {
            var property = address(key)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
            var data = [UInt32](repeating: 0, count: Int(size) / 4)
            guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &data) == noErr else { return [] }
            return data
        }
        let processes = Set(values(system, kAudioHardwarePropertyProcessObjectList))
        let current = processes.union([system])
        for id in current.symmetricDifference(watched) {
            var property = address(id == system ? kAudioHardwarePropertyProcessObjectList
                                                : kAudioProcessPropertyIsRunningOutput)
            if current.contains(id) {
                AudioObjectAddPropertyListenerBlock(id, &property, .main, changed)
            } else {
                AudioObjectRemovePropertyListenerBlock(id, &property, .main, changed)
            }
        }
        watched = current
        return Set(processes.compactMap { process in
            guard values(process, kAudioProcessPropertyIsRunningOutput).first == 1,
                  let pid = values(process, kAudioProcessPropertyPID).first else { return nil }
            return Int32(bitPattern: pid)
        })
    }
}

// Draw one Retina strip per button so the entire tab remains a single click/drop target.
private func strip(_ apps: [App], limit: Int, at url: URL) throws {
    let shown = min(limit, apps.count)
    let width = shown * 44 + (shown < apps.count ? 42 : 0)
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 48,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    func text(_ value: String, x: Int, y: Int, size: CGFloat) {
        (value as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: NSColor.white])
    }
    // Keep the speaker visible when a busy tab collapses to a +N count.
    let icons = apps.count > shown ? apps.sorted { $0.playing && !$1.playing } : apps
    for (index, app) in icons.prefix(shown).enumerated() {
        let x = index * 44
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.draw(in: NSRect(x: x, y: 4, width: 40, height: 40))
        if app.playing {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            let speaker = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)
            let rect = NSRect(x: x, y: 0, width: 26, height: 26)
            context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            speaker?.draw(in: rect)
            NSColor.white.setFill()
            rect.fill(using: .sourceAtop)
            context.cgContext.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
        }
        if let badge = app.badge {
            let w = 10 + 9 * badge.count
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: NSRect(x: x + 44 - w, y: 27, width: w, height: 21),
                         xRadius: 10, yRadius: 10).fill()
            text(badge, x: x + 49 - w, y: 28, size: 15)
        }
    }
    if shown < apps.count { text("+\(apps.count - shown)", x: shown * 44, y: 10, size: 20) }
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: url, options: .atomic)
}

private struct Tab: Equatable {
    let caption: String, apps: [App], limit: Int
    let active: Bool, visible: Bool, drawn: Bool, hovered: Bool
}

final class WorkspaceBar {
    private let fontSize = ProcessInfo.processInfo.environment["BAR_FONT_SIZE"] ?? "18"
    private let iconScale = Double(ProcessInfo.processInfo.environment["APP_ICON_SCALE"] ?? "") ?? 0.55
    private func stripWidth(_ count: Int, limit: Int) -> Int {
        let pixels = 44 * min(count, limit) + (count > limit ? 42 : 0)
        return Int(ceil(Double(pixels) * iconScale))
    }
    private let playback = Playback()
    private let environment = ProcessInfo.processInfo.environment
    private let queue = DispatchQueue(label: "workspace.metadata", qos: .userInitiated)
    private var previous = [String: Tab]()
    private var revisions = Set<String>()
    private var busy = false, pending = false
    private var scanning = false
    private var nextScan: TimeInterval = 0
    private var players = [Int32: Set<String>]()
    private(set) var order = (1...10).map(String.init)
    var visibleNumbers: [String] { order.filter { previous[$0]?.drawn == true } }
    var specialCaption: String { previous["special"]?.caption ?? "✦" }
    private var snapshot: ([String: [App]], String, Set<String>)?
    func redisplay() {
        if let (apps, focused, displayed) = snapshot { paint(apps, focused: focused, displayed: displayed) }
        else { refresh() }
    }
    func invalidateLetters() {
        previous["special"] = nil
        for id in specialWorkspaces { previous[id] = nil }
    }

    private let orderFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/aerospace-tab-order")

    init() {
        guard let data = try? String(contentsOf: orderFile, encoding: .utf8) else { return }
        let saved = data.split(separator: " ").map(String.init)
        if saved.count == order.count && Set(saved) == Set(order) { order = saved }
    }

    private func arrange(_ ids: [String]) -> [String] {
        ids.flatMap { ["--move", "space." + $0, "before", "space_new"] }
    }

    func commit(_ proposed: [String], resetting args: [String]) {
        if proposed != order {
            do {
                try proposed.joined(separator: " ").write(to: orderFile, atomically: true, encoding: .utf8)
                order = proposed
            } catch { fputs("Could not save tab order: \(error)\n", stderr) }
        }
        var reset = args + arrange(order)
        for (i, id) in order.enumerated() { reset += ["--set", "space." + id, "icon=\(i + 1)"] }
        runBar(reset)
        specialBounds = nil
        redisplay()
    }

    func refresh() {
        if busy { pending = true; return }
        busy = true
        let executable = aerospacePath
        queue.async {
            func query(_ arguments: [String]) -> Data? {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.standardOutput = pipe
                do { try process.run() } catch { return nil }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return process.terminationStatus == 0 ? data : nil
            }
            let data = query(["list-windows", "--all", "--json", "--format",
                              "%{workspace}%{app-bundle-path}%{app-pid}%{window-title}"])
            let windows = data.flatMap { try? JSONDecoder().decode([Window].self, from: $0) }
            let visible = query(["list-workspaces", "--monitor", "all", "--visible", "--format",
                                 "%{workspace}|%{workspace-is-focused}"]).flatMap { String(data: $0, encoding: .utf8) }
            let audio = self.playback.active()
            DispatchQueue.main.async {
                self.busy = false
                if let windows, let visible {
                    self.render(windows, visible: visible, audio: audio)
                }
                if self.pending { self.pending = false; self.refresh() }
            }
        }
    }

    private func render(_ windows: [Window], visible: String, audio: Set<Int32>) {
        let rows = visible.split(separator: "\n").map { $0.split(separator: "|") }
        guard let current = rows.first(where: { $0.last == "true" })?.first,
              !current.isEmpty else { return }
        let focused = String(current)
        let displayed = Set(rows.compactMap { $0.first.map(String.init) })
        // Keep AX work off the navigation and rendering paths. Reuse the
        // existing refresh events and discard matches once playback stops.
        let output = outputWindows(windows, audio: audio)
        let shared = output.filter { Set($0.value.map(\.space)).count > 1 }
        players = players.filter { pid, titles in
            shared[pid]?.contains { titles.contains($0.title ?? "") } == true
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !shared.isEmpty && !scanning && now >= nextScan && AXIsProcessTrusted() {
            scanning = true
            let ids = Array(shared.keys)
            DispatchQueue.global(qos: .utility).async {
                var matches = [Int32: Set<String>]()
                for pid in ids {
                    let titles = playerTitles(pid)
                    if !titles.isEmpty { matches[pid] = titles }
                }
                DispatchQueue.main.async {
                    self.scanning = false
                    self.nextScan = ProcessInfo.processInfo.systemUptime + 2
                    if matches != self.players {
                        self.players = matches
                        self.refresh()
                    }
                }
            }
        }
        let groups = workspaceApps(windows, output: output, players: players)
        snapshot = (groups, focused, displayed)
        if let drag = tabDrag {
            let current = order.filter { groups[$0] != nil || displayed.contains($0) }
            guard current != drag.ids else { return }
            tabDrag = nil
            drag.finish(nil)
        } else {
            paint(groups, focused: focused, displayed: displayed)
        }
    }

    private func paint(_ apps: [String: [App]], focused: String, displayed: Set<String>) {
        guard let cache = environment["THEME_CACHE"] else { return }
        var groups = apps
        let numbers = order.filter { groups[$0] != nil || displayed.contains($0) }
        let letters = specialExpanded ? specialWorkspaces : []
        var alerts = [App]()
        if !specialExpanded {
            for app in specialWorkspaces.flatMap({ groups[$0] ?? [] }) where app.alert {
                alerts.mergeApp(app)
            }
        }
        groups["special"] = alerts
        let shown = numbers + letters + ["special"]
        let width = Int(displays.map { $0.frame.width }.min() ?? 0)
        // Reserve the status cluster and the + button. Shrink the title before icons.
        let budget = max(0, width - 530 - shown.count * 40)
        var limit = shown.map { groups[$0]?.count ?? 0 }.max() ?? 0
        func pixels() -> Int {
            shown.reduce(0) { total, id in
                let n = groups[id]?.count ?? 0
                return total + (n == 0 || limit == 0 ? 0 : 5 + stripWidth(n, limit: limit))
            }
        }
        while limit > 0 && pixels() > budget { limit -= 1 }
        // In compact mode reserve a single icon for each playing workspace.
        if limit == 0 {
            for id in shown {
                groups[id] = groups[id]?.first(where: \.playing).map { [$0] } ?? []
            }
            limit = 1
        }
        let titleWidth = width - 2 * max(480, shown.count * 40 + pixels() + 55)
        var args = previous.isEmpty ? arrange(order) : []
        let chars = specialExpanded ? 0 : max(0, min(width / 30, titleWidth / 11))
        if chars != titleChars {
            args += ["--set", "front_app", "drawing=\(chars > 4 ? "on" : "off")", "label.max_chars=\(max(1, chars))"]
        }
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var pulses = [String: String]()
        var next = [String: Tab]()
        let primary = environment["PRIMARY"]!, normal = environment["ON_BACKGROUND"]!
        let tint = environment["SURFACE_TINT"]!, selected = environment["ON_PRIMARY"]!
        let clear = "0x00000000", edge = environment["SURFACE_VARIANT"]!
        let controls = ["space_new", "appearance"]
        for name in controls {
            let hovered = feedback.hovered == name
            guard hovered != (highlightedControl == name) else { continue }
            args += ["--animate", "sin", "3", "--set", name,
                     "background.color=" + (hovered ? "0x40" + primary.suffix(6) : clear),
                     "background.border_color=" + (hovered ? tint : edge),
                     "background.border_width=\(hovered ? 2 : 1)"]
        }
        for id in order + specialWorkspaces + ["special"] {
            let special = id == "special", letter = specialWorkspaces.contains(id)
            let name = special ? id : (letter ? "special." : "space.") + id
            let caption = special ? (specialExpanded ? " " : specialWorkspaces.contains(focused) ? focused : "✦") : (letter ? id : String(order.firstIndex(of: id)! + 1))
            let active = special ? specialWorkspaces.contains(caption) : focused == id
            let apps = groups[id] ?? []
            let tab = Tab(caption: caption, apps: apps, limit: min(limit, apps.count),
                          active: active, visible: displayed.contains(id), drawn: shown.contains(id),
                          hovered: feedback.hovered == name)
            next[id] = tab
            let old = previous[id]
            if old == tab { continue }
            if !tab.drawn {
                if !letter { args += ["--set", name, "drawing=off"] }
                continue
            }
            let fill: String
            if active { fill = primary }
            else if tab.visible { fill = (tab.hovered ? "0x99" : "0x73") + primary.suffix(6) }
            else { fill = tab.hovered ? "0x40" + primary.suffix(6) : clear }
            let attention = apps.contains { $0.badge != nil }
            let border: String
            if attention { border = environment["ERROR"]! }
            else if tab.hovered && active { border = selected }
            else { border = active || tab.visible || tab.hovered || (special && specialExpanded) ? tint : edge }
            let hoverChanged = old != nil && old?.hovered != tab.hovered
            if motion || letter || hoverChanged {
                args += ["--animate", "sin", hoverChanged ? "3" : letter ? "5" : "7"]
            }
            if motion && attention && old?.apps.compactMap(\.badge) != apps.compactMap(\.badge) {
                pulses[name] = String(fill)
            }
            args += ["--set", name, "drawing=on", "icon=\(caption)", "background.color=\(fill)",
                     "background.border_color=\(border)", "background.border_width=\(tab.hovered ? 2 : 1)", "icon.color=\(active || tab.visible ? selected : normal)",
                     "icon.font=JetBrainsMono Nerd Font:\(active || tab.visible ? "Bold" : "Regular"):\(fontSize).0"]
            if letter { args.append("label.background.image.scale=\(iconScale)") }
            if special && !specialExpanded { args.append("background.image.drawing=off") }
            if tab.limit == 0 { args.append("label.drawing=off"); continue }
            if old?.apps != apps || old?.limit != tab.limit || old?.drawn != true {
                let rev = revisions.contains(id) ? "a" : "b"
                let url = URL(fileURLWithPath: cache).appendingPathComponent("tab-\(id)-\(rev).png")
                do {
                    try strip(apps, limit: tab.limit, at: url)
                    let width = stripWidth(apps.count, limit: tab.limit)
                    args += ["label.drawing=on", "label.width=\(width + 5)",
                             "label.background.drawing=on", "label.background.image=\(url.path)"]
                    if rev == "a" { revisions.remove(id) } else { revisions.insert(id) }
                } catch { args.append("label.drawing=off"); next[id] = nil }
            }
        }
        // Queue one pulse per new alert, with no repeating timer or idle redraws.
        for (name, fill) in pulses {
            args += ["--animate", "sin", "42", "--set", name, "background.color=\(environment["ERROR"]!)",
                     "--animate", "sin", "42", "--set", name, "background.color=\(fill)"]
        }
        if args.isEmpty || runBar(args) != nil {
            let buttons = numbers.map { "space." + $0 } + controls + ["special"] + letters.map { "special." + $0 }
            if next.contains(where: { key, tab in
                previous[key]?.drawn != tab.drawn || previous[key]?.limit != tab.limit ||
                previous[key]?.apps.count != tab.apps.count || previous[key]?.caption != tab.caption
            }) {
                specialBounds = nil
                feedback.clearLayout()
            }
            feedback.measure(buttons)
            highlightedControl = controls.first { $0 == feedback.hovered }
            previous = next
            titleChars = chars
        }
    }
    private var highlightedControl: String?
    private var titleChars = -1
}

// SketchyBar cannot rotate text. Cache one short turn of the four-point star
// and reuse those frames in reverse on exit, skipping late frames.
final class Spark {
    private var frames = [String]()
    private var start: TimeInterval?
    private var opening = false
    private var last = -1

    func turn(open: Bool) {
        guard let cache = ProcessInfo.processInfo.environment["THEME_CACHE"] else { return }
        // Use the entire button as the image canvas, independent of glyph metrics.
        let width = (Int(ProcessInfo.processInfo.environment["SPECIAL_WIDTH"] ?? "") ?? 34) * 2
        if frames.count != 9 {
            frames.removeAll()
            for i in 0...8 {
                let path = URL(fileURLWithPath: cache).appendingPathComponent("spark-\(i).png")
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: buttonHeight * 2,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                    let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else { return }
                context.translateBy(x: CGFloat(width) / 2, y: CGFloat(buttonHeight))
                let progress = CGFloat(i) / 8
                context.rotate(by: -1.25 * .pi * (1 - pow(1 - progress, 2)))
                context.scaleBy(x: 1.125, y: 1.125)
                context.setFillColor(gray: 1, alpha: 1)
                context.move(to: CGPoint(x: 0, y: 16))
                for _ in 0..<4 {
                    context.addQuadCurve(to: CGPoint(x: 16, y: 0), control: .zero)
                    context.rotate(by: -.pi / 2)
                }
                context.fillPath()
                guard let png = bitmap.representation(using: .png, properties: [:]),
                      (try? png.write(to: path, options: .atomic)) != nil else { frames.removeAll(); return }
                frames.append(path.path)
            }
        }
        opening = open
        last = -1
        start = ProcessInfo.processInfo.systemUptime
    }

    func tick(_ now: TimeInterval) {
        guard let start, frames.count == 9 else { return }
        if !opening && tabs.specialCaption != "✦" { self.start = nil; return }
        let step = min(8, max(0, Int((now - start) * 8 / 0.14)))
        guard step != last else { return }
        last = step
        if step == 8 { self.start = nil }
        if !opening && step == 8 {
            runBar(["--set", "special", "background.image.drawing=off", "icon=" + tabs.specialCaption])
        } else {
            runBar(["--set", "special", "icon= ", "background.image=" + frames[opening ? step : 8 - step],
                    "background.image.drawing=on"])
        }
    }
}
