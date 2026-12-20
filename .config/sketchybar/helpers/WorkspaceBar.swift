import AppKit
import CoreAudio

private struct Window: Decodable {
    let id: CGWindowID
    let space: String
    let path: String?, title: String?
    let pid: Int32
    enum CodingKeys: String, CodingKey {
        case id = "window-id", space = "workspace", path = "app-bundle-path"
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
    if title.hasPrefix("🔔") { return "•" }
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

private func axValue<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key as CFString, &value)
    return value as? T
}

private func dockBadge(_ value: String) -> String? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text != "0" else { return nil }
    if let count = Int(text) { return count > 99 ? "99+" : String(count) }
    if text == "99+" { return text }
    return reportedBadge(text) ?? "•"
}

// Read badges on the existing metadata queue. Only badged items need a URL lookup.
private func dockBadges() -> [String: String] {
    guard AXIsProcessTrusted(),
          let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
    let root = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.1)
    let lists: [AXUIElement] = axValue(root, "AXChildren") ?? []
    var badges = [String: String]()
    for list in lists {
        let items: [AXUIElement] = axValue(list, "AXChildren") ?? []
        for item in items {
            guard let status: String = axValue(item, "AXStatusLabel"),
                  let badge = dockBadge(status), let url: URL = axValue(item, "AXURL") else { continue }
            badges[url.path] = badge
        }
    }
    return badges
}

// Notification Center can also announce apps that never set a Dock badge.
// Match only app identities. Never log or cache a banner's contents.
private final class BannerObserver {
    private var observer: AXObserver?
    private var pid: pid_t?
    private var pending: DispatchWorkItem?

    func connect() {
        guard AXIsProcessTrusted(),
              let process = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first,
              process.processIdentifier != pid else { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        let id = process.processIdentifier
        let root = AXUIElementCreateApplication(id)
        var next: AXObserver?
        let result = AXObserverCreate(id, { _, _, _, context in
            guard let context else { return }
            Unmanaged<BannerObserver>.fromOpaque(context).takeUnretainedValue().schedule()
        }, &next)
        guard result == .success, let next else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in ["AXWindowCreated", "AXCreated"] {
            AXObserverAddNotification(next, root, event as CFString, context)
        }
        observer = next
        pid = id
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(next), .commonModes)
    }

    private func schedule() {
        pending?.cancel()
        guard let pid else { return }
        let work = DispatchWorkItem {
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.1)
            let windows: [AXUIElement] = axValue(root, "AXWindows") ?? []
            let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            var paths = Set<String>()
            for window in windows {
                let subrole: String = axValue(window, "AXSubrole") ?? ""
                guard ["AXNotificationCenterBanner", "AXNotificationCenterAlert"].contains(subrole) else { continue }
                var nodes = [window]
                var index = 0
                while index < min(nodes.count, 24) {
                    let node = nodes[index]
                    index += 1
                    let role: String = axValue(node, "AXRole") ?? ""
                    if index == 1 || role == "AXImage" || role == "AXGroup" {
                        let label: String = axValue(node, "AXDescription") ?? ""
                        let name = label.split(separator: ",", maxSplits: 1).first.map(String.init)
                        if let name, let app = apps.first(where: { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }),
                           let path = app.bundleURL?.path {
                            paths.insert(path)
                            break
                        }
                    }
                    let children: [AXUIElement] = axValue(node, "AXChildren") ?? []
                    nodes.append(contentsOf: children.prefix(24))
                }
            }
            let sources = paths
            DispatchQueue.main.async { tabs.receiveBanners(sources) }
        }
        pending = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(180), execute: work)
    }
}

private extension Array where Element == App {
    mutating func mergeApp(_ app: App) {
        if let i = firstIndex(where: { $0.path == app.path }) {
            self[i].playing = self[i].playing || app.playing
            if let badge = app.badge, badge != "•" || self[i].badge == nil { self[i].badge = badge }
        } else {
            append(app)
        }
    }
}

// Resolve the optional AX bridge at runtime. Fall back to a unique title
// when macOS cannot supply the same window number as AeroSpace.
private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
private let windowNumber = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
    .map { unsafeBitCast($0, to: WindowNumber.self) }

private struct PlayerMatches {
    var live = Set<CGWindowID>()
    var playing = Set<CGWindowID>()
    private(set) var missed = Set<CGWindowID>()

    mutating func update(_ ids: Set<CGWindowID>) {
        live = ids
        playing.formIntersection(ids)
        missed.formIntersection(ids)
    }

    mutating func accept(_ found: Set<CGWindowID>) {
        // Tolerate one incomplete scan, but switch immediately to a new source.
        let grace = found.isSubset(of: playing) ? playing.subtracting(found).subtracting(missed) : []
        playing = found.union(grace).intersection(live)
        missed = grace
    }
}

// Like the Windows helper, look for Pause and Mute in the same player panel.
// Read only button descriptions, never invoke controls or inspect page text.
private func playerWindows(_ pid: Int32, candidates: [Window]) -> Set<CGWindowID> {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.1)
    func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &result)
        return result
    }
    let windows = attribute(app, "AXWindows") as? [AXUIElement] ?? []
    var matches = Set<CGWindowID>()
    for window in windows {
        var id: CGWindowID = 0
        if windowNumber?(window, &id) != .success || id == 0 {
            guard let title = attribute(window, "AXTitle") as? String, !title.isEmpty else { continue }
            let hits = candidates.filter { $0.title == title }
            guard hits.count == 1 else { continue }
            id = hits[0].id
        }
        guard candidates.contains(where: { $0.id == id }) else { continue }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        var remaining = 900
        var pause = Set<AXUIElement>(), mute = Set<AXUIElement>()
        func search(_ node: AXUIElement, parent: AXUIElement?, grandparent: AXUIElement?, depth: Int) -> Bool {
            guard depth < 36, remaining > 0, ProcessInfo.processInfo.systemUptime < deadline else { return false }
            remaining -= 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node, ["AXRole", "AXChildren"] as CFArray,
                [], &values) == .success, let fields = values as? [Any], fields.count == 2 else { return false }
            let role = fields[0] as? String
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
            let children = fields[1] as? [AXUIElement] ?? []
            return children.contains { search($0, parent: node, grandparent: parent, depth: depth + 1) }
        }
        if search(window, parent: nil, grandparent: nil, depth: 0) { matches.insert(id) }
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
                           players: Set<CGWindowID> = [], badges: [String: String] = [:]) -> [String: [App]] {
    var groups = [String: [App]]()
    // A missed or pending AX scan must never light every window of a shared PID.
    let playingSpaces = output.mapValues { candidates -> Set<String> in
        let spaces = Set(candidates.map(\.space))
        guard spaces.count > 1 else { return spaces }
        return Set(candidates.filter { players.contains($0.id) }.map(\.space))
    }
    for window in windows {
        guard let path = window.path ?? NSRunningApplication(processIdentifier: window.pid)?.bundleURL?.path else { continue }
        let playing = playingSpaces[window.pid]?.contains(window.space) == true
        groups[window.space, default: []].mergeApp(App(path: path,
            badge: reportedBadge(window.title ?? ""), playing: playing))
    }
    // A Dock badge identifies an app, not an individual window. Prefer
    // window-title evidence and never flag unrelated tabs of a shared app.
    for (path, badge) in badges {
        let spaces = groups.keys.filter { groups[$0]?.contains { $0.path == path } == true }
        if spaces.count == 1, let space = spaces.first,
           let i = groups[space]?.firstIndex(where: { $0.path == path }),
           groups[space]?[i].badge == nil || groups[space]?[i].badge == "•" {
            groups[space]?[i].badge = badge
        }
    }
    return groups
}

func testWorkspaceAudio() {
    let windows = ["3", "I", "S", "S"].enumerated().map { Window(id: UInt32($0), space: $1, path: "Browser.app", title: "Same", pid: 1) }
        + [Window(id: 4, space: "W", path: "Music.app", title: nil, pid: 2),
           Window(id: 5, space: "D", path: "Browser.app", title: nil, pid: 3)]
    precondition(dockBadge("0") == nil && dockBadge("121") == "99+" && dockBadge("!") == "•")
    let notified = workspaceApps(windows, output: [:], badges: ["Music.app": "4", "Browser.app": "7"])
    precondition(notified["W"]?.first?.badge == "4" && notified["I"]?.first?.badge == nil)
    precondition(workspaceApps(windows, output: [:])["W"]?.first?.badge == nil)
    var state = PlayerMatches()
    state.update([1, 2])
    state.accept([1])
    state.accept([])
    precondition(state.playing == [1])
    state.accept([2])
    precondition(state.playing == [2])
    state.accept([])
    state.accept([])
    precondition(state.playing.isEmpty)
    state.accept([1, 2])
    state.update([2])
    precondition(state.playing == [2])
    state.update([])
    state.accept([1])
    precondition(state.playing.isEmpty)
    let both = outputWindows(windows, audio: [1, 2])
    let active = workspaceApps(windows, output: both)
    precondition(active["W"]?.first?.playing == true)
    for id in ["3", "I", "S"] {
        precondition(active[id]?.count == 1 && active[id]?.first?.playing == false)
    }
    for audio: Set<Int32> in [[1], [1, 2], [1]] {
        let playing = workspaceApps(windows, output: outputWindows(windows, audio: audio), players: [0])
        precondition(playing["3"]?.first?.playing == true)
        precondition(playing["W"]?.first?.playing == audio.contains(2))
        precondition(playing["I"]?.first?.playing == false && playing["S"]?.first?.playing == false)
    }
    let matched = workspaceApps(windows, output: both, players: [0, 2])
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

// Badges reflect unread state. Attention lasts only until the workspace is visited.
private struct Attention {
    private struct Key: Hashable {
        let space: String
        let app: String
    }
    private var previous: [Key: String]?
    private var pending = Set<Key>()
    private(set) var fresh = Set<String>()
    var spaces: Set<String> { Set(pending.map(\.space)) }

    mutating func update(_ groups: [String: [App]], focused: String, banners: Set<String> = []) {
        var current = [Key: String]()
        fresh.removeAll()
        for (space, apps) in groups {
            for app in apps {
                guard let badge = app.badge else { continue }
                let key = Key(space: space, app: app.path)
                current[key] = badge
                guard let previous else { continue }
                let old = previous[key]
                if banners.contains(app.path) || old == nil || count(badge) > count(old) {
                    if space != focused { pending.insert(key) }
                    fresh.insert(space)
                }
            }
        }
        pending = pending.filter { $0.space != focused && current[$0] != nil }
        previous = current
    }

    private func count(_ badge: String?) -> Int {
        guard let badge else { return 0 }
        return badge == "99+" ? 100 : Int(badge) ?? 1
    }

    mutating func didPaint() { fresh.removeAll() }
}

func testAttention() {
    precondition(reportedBadge("🔔 Terminal") == "•")
    precondition(reportedBadge("Notes 🔔") == nil)
    var state = Attention()
    func update(_ badge: String?, focus: String = "1") {
        let app = App(path: "Chat.app", badge: badge, playing: false)
        state.update(["D": [app]], focused: focus)
    }
    update("4")
    precondition(state.spaces.isEmpty && state.fresh.isEmpty)
    update("5")
    precondition(state.spaces == ["D"] && state.fresh == ["D"])
    update("5")
    precondition(state.spaces == ["D"] && state.fresh.isEmpty)
    update("5", focus: "D")
    update("5")
    precondition(state.spaces.isEmpty)
    update("3")
    precondition(state.spaces.isEmpty)
    update("4")
    precondition(state.spaces == ["D"])
    update(nil)
    precondition(state.spaces.isEmpty)
    update("•")
    precondition(state.fresh == ["D"])
    update("6", focus: "D")
    precondition(state.spaces.isEmpty && state.fresh == ["D"])
    state.didPaint()
    update("6", focus: "D")
    precondition(state.fresh.isEmpty && state.spaces.isEmpty)
}

private struct Tab: Equatable {
    let caption: String, apps: [App], limit: Int
    let active: Bool, visible: Bool, drawn: Bool, hovered: Bool, attention: Bool
}

// Keep keyboard slots and captions aligned without moving any windows.
func compactedOrder(_ order: [String], shown: Set<String>) -> [String] {
    order.filter { shown.contains($0) } + order.filter { !shown.contains($0) }
}

final class WorkspaceBar {
    private let fontSize = ProcessInfo.processInfo.environment["BAR_FONT_SIZE"] ?? "18"
    private let iconScale = Double(ProcessInfo.processInfo.environment["APP_ICON_SCALE"] ?? "") ?? 0.55
    private func stripWidth(_ count: Int, limit: Int) -> Int {
        let pixels = 44 * min(count, limit) + (count > limit ? 42 : 0)
        return Int(ceil(Double(pixels) * iconScale))
    }
    private let playback = Playback()
    private let banners = BannerObserver()
    private var pendingBanners = Set<String>()
    private var dock: [String: String]?
    private var attentionState = Attention()
    private var newBanners = Set<String>()
    private var lastDockRead: TimeInterval = 0
    private var checkingDock = false

    // Reuse refresh events without making navigation wait for Dock IPC.
    private func checkDock() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !checkingDock, now - lastDockRead >= 4 else { return }
        checkingDock = true
        lastDockRead = now
        DispatchQueue.global(qos: .utility).async {
            let counts = dockBadges()
            DispatchQueue.main.async {
                self.checkingDock = false
                if counts != self.dock {
                    self.dock = counts
                    self.refresh()
                }
            }
        }
    }

    func receiveBanners(_ paths: Set<String>) {
        pendingBanners.formUnion(paths)
        newBanners.formUnion(paths)
        lastDockRead = 0
        refresh()
    }

    private var environment = ProcessInfo.processInfo.environment

    func applyPalette(_ colors: [String: String]) {
        environment.merge(colors) { _, new in new }
        previous.removeAll()
        highlightedControl = nil
        redisplay()
    }
    private let queue = DispatchQueue(label: "workspace.metadata", qos: .userInitiated)
    private var previous = [String: Tab]()
    private var revisions = Set<String>()
    private var busy = false, pending = false
    private var scanning = false
    private var nextScan: TimeInterval = 0
    private var players = [Int32: PlayerMatches]()
    private var scanGeneration = 0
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

    private let specialFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/aerospace-special-order")
    private(set) var letters = specialWorkspaces

    private func readOrder(_ file: URL, fallback: [String]) -> [String] {
        guard let data = try? String(contentsOf: file, encoding: .utf8) else { return fallback }
        let saved = data.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return saved.sorted() == fallback.sorted() ? saved : fallback
    }

    func reloadOrder() {
        guard tabDrag == nil else { return }
        let numbers = readOrder(orderFile, fallback: order)
        let specials = readOrder(specialFile, fallback: letters)
        guard numbers != order || specials != letters else { return }
        order = numbers
        letters = specials
        previous.removeAll()
        specialBounds = nil
    }

    private func arrange(_ ids: [String]) -> [String] {
        ids.flatMap { ["--move", "space." + $0, "before", "space_new"] }
    }

    private func saveOrder(_ proposed: [String]) {
        if proposed != order {
            do {
                try proposed.joined(separator: " ").write(to: orderFile, atomically: true, encoding: .utf8)
                order = proposed
            } catch { fputs("Could not save tab order: \(error)\n", stderr) }
        }
    }

    func commit(_ proposed: [String], resetting args: [String]) {
        saveOrder(proposed)
        var reset = args + arrange(order)
        for (i, id) in order.enumerated() { reset += ["--set", "space." + id, "icon=\(i + 1)"] }
        runBar(reset)
        specialBounds = nil
        redisplay()
    }

    func refresh() {
        if busy { pending = true; return }
        busy = true
        banners.connect()
        checkDock()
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
                              "%{window-id}%{workspace}%{app-bundle-path}%{app-pid}%{window-title}"])
            let windows = data.flatMap { try? JSONDecoder().decode([Window].self, from: $0) }
            let visible = query(["list-workspaces", "--monitor", "all", "--visible", "--format",
                                 "%{workspace}|%{workspace-is-focused}"]).flatMap { String(data: $0, encoding: .utf8) }
            let audio = self.playback.active()
            DispatchQueue.main.async {
                self.busy = false
                if let windows, let visible {
                    self.render(windows, visible: visible, audio: audio, counts: self.dock ?? [:])
                }
                if self.pending { self.pending = false; self.refresh() }
            }
        }
    }

    private func render(_ windows: [Window], visible: String, audio: Set<Int32>, counts: [String: String]) {
        let rows = visible.split(separator: "\n").map { $0.split(separator: "|") }
        guard let current = rows.first(where: { $0.last == "true" })?.first,
              !current.isEmpty else { return }
        let focused = String(current)
        let displayed = Set(rows.compactMap { $0.first.map(String.init) })
        // Keep AX work off the navigation and rendering paths. Reuse the
        // existing refresh events and discard matches once playback stops.
        let output = outputWindows(windows, audio: audio)
        let shared = output.filter { Set($0.value.map(\.space)).count > 1 }
        let live = shared.mapValues { Set($0.map(\.id)) }
        if live != players.mapValues(\.live) {
            scanGeneration += 1
            nextScan = 0
            players = players.filter { live[$0.key] != nil }
            for (pid, ids) in live { players[pid, default: PlayerMatches()].update(ids) }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !shared.isEmpty && !scanning && now >= nextScan && AXIsProcessTrusted() {
            scanning = true
            let generation = scanGeneration
            let first = nextScan == 0
            DispatchQueue.global(qos: .utility).async {
                let matches = shared.map { ($0.key, playerWindows($0.key, candidates: $0.value)) }
                DispatchQueue.main.async {
                    self.scanning = false
                    guard generation == self.scanGeneration else {
                        if !self.players.isEmpty { self.refresh() }
                        return
                    }
                    var retry = first && matches.contains { $0.1.isEmpty }
                    var changed = false
                    for (pid, ids) in matches {
                        let before = self.players[pid]?.playing
                        self.players[pid]?.accept(ids)
                        if self.players[pid]?.missed.isEmpty == false { retry = true }
                        if before != self.players[pid]?.playing { changed = true }
                    }
                    self.nextScan = ProcessInfo.processInfo.systemUptime + (retry ? 0.5 : 2)
                    if changed { self.refresh() }
                    if retry {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            if generation == self.scanGeneration { self.refresh() }
                        }
                    }
                }
            }
        }
        pendingBanners.formIntersection(windows.compactMap(\.path))
        if let front = NSWorkspace.shared.frontmostApplication?.bundleURL?.path {
            pendingBanners.remove(front)
        }
        var badges = counts
        for path in pendingBanners where badges[path] == nil { badges[path] = "•" }
        pendingBanners.subtract(counts.keys)
        let groups = workspaceApps(windows, output: output, players: Set(players.values.flatMap(\.playing)), badges: badges)
        // Wait for the first async Dock read before establishing the baseline.
        if dock != nil {
            attentionState.update(groups, focused: focused, banners: newBanners)
            newBanners.removeAll()
        }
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
        let occupiedOrDisplayed = displayed.union(groups.keys)
        reloadOrder()
        let oldOrder = order
        saveOrder(compactedOrder(order, shown: occupiedOrDisplayed))
        let numbers = order.filter { occupiedOrDisplayed.contains($0) }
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
        // Reserve the right-side status items and the + button.
        let budget = max(0, width - 530 - shown.count * 40)
        var limit = shown.map { groups[$0]?.count ?? 0 }.max() ?? 0
        func pixels() -> Int {
            shown.reduce(0) { total, id in
                let n = groups[id]?.count ?? 0
                return total + (n == 0 || limit == 0 ? 0 : 5 + stripWidth(n, limit: limit))
            }
        }
        while limit > 0 && pixels() > budget { limit -= 1 }
        // Keep alerts visible even when the normal icon strips do not fit.
        if limit == 0 {
            for id in shown {
                groups[id] = groups[id]?.filter(\.alert) ?? []
            }
            limit = 1
        }
        var args = (previous.isEmpty || oldOrder != order) ? arrange(order) : []
        if previous.isEmpty {
            for id in self.letters.reversed() {
                args += ["--move", "special." + id, "after", "special"]
            }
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
                     "background.border_width=\(name == "appearance" ? 0 : (hovered ? 2 : 1))"]
        }
        var pending = attentionState.spaces
        var fresh = attentionState.fresh
        if !specialExpanded {
            if !pending.isDisjoint(with: specialWorkspaces) { pending.insert("special") }
            if !fresh.isDisjoint(with: specialWorkspaces) { fresh.insert("special") }
        }
        for id in order + specialWorkspaces + ["special"] {
            let special = id == "special", letter = specialWorkspaces.contains(id)
            let name = special ? id : (letter ? "special." : "space.") + id
            let caption: String
            if special {
                let focusedLetter = self.letters.firstIndex(of: focused).map { specialWorkspaces[$0] }
                caption = specialExpanded ? " " : (focusedLetter ?? "✦")
            } else if letter {
                caption = specialWorkspaces[self.letters.firstIndex(of: id)!]
            } else {
                caption = String(order.firstIndex(of: id)! + 1)
            }
            let active = special ? specialWorkspaces.contains(caption) : focused == id
            let apps = groups[id] ?? []
            let tab = Tab(caption: caption, apps: apps, limit: min(limit, apps.count),
                          active: active, visible: displayed.contains(id), drawn: shown.contains(id),
                          hovered: feedback.hovered == name, attention: pending.contains(id))
            next[id] = tab
            let old = previous[id]
            if old == tab && !fresh.contains(id) { continue }
            if !tab.drawn {
                if !letter { args += ["--set", name, "drawing=off"] }
                continue
            }
            let attention = tab.attention
            let fill: String
            if active { fill = primary }
            else if attention { fill = (tab.hovered ? "0x88" : "0x50") + environment["ERROR"]!.suffix(6) }
            else if tab.visible { fill = (tab.hovered ? "0x99" : "0x73") + primary.suffix(6) }
            else { fill = tab.hovered ? "0x40" + primary.suffix(6) : clear }
            let border: String
            if attention { border = environment["ERROR"]! }
            else if tab.hovered && active { border = selected }
            else { border = active || tab.visible || tab.hovered || (special && specialExpanded) ? tint : edge }
            let hoverChanged = old != nil && old?.hovered != tab.hovered
            if motion || letter || hoverChanged {
                args += ["--animate", "sin", hoverChanged ? "3" : letter ? "5" : "7"]
            }
            if fresh.contains(id) { pulses[name] = fill }
            args += ["--set", name, "drawing=on", "icon=\(caption)", "background.color=\(fill)",
                     "background.border_color=\(border)", "background.border_width=\(tab.hovered || attention ? 2 : 1)", "icon.color=\(active || tab.visible ? selected : normal)",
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
            attentionState.didPaint()
            previous = next
        }
    }
    private var highlightedControl: String?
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
