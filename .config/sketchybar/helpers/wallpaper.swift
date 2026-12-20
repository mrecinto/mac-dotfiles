import AppKit

func pairedImage(for current: URL, dark: Bool) -> URL? {
    let folder = current.deletingLastPathComponent()
    let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Wallpapers")
    guard folder.path.hasPrefix(root.path + "/") else { return nil }

    func appearance(_ url: URL) -> Bool? {
        let words = url.deletingPathExtension().lastPathComponent.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
        // The final marker wins for names like F43-DAY_final_night_(small).
        for word in words.reversed() {
            if word == "night" || word == "dark" { return true }
            if word == "day" || word == "light" { return false }
        }
        return nil
    }

    guard appearance(current) == !dark,
          let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    else { return nil }
    let matches = files.filter {
        appearance($0) == dark && NSImage(contentsOf: $0) != nil
    }
    return matches.count == 1 ? matches.first : nil
}

let workspace = NSWorkspace.shared
// macOS may still report the old URL immediately after a switch.
let screens = NSScreen.screens
guard let main = screens.first else { exit(1) }
var wallpaper = workspace.desktopImageURL(for: main)
if let mode = CommandLine.arguments.dropFirst().first {
    for screen in screens {
        guard let current = workspace.desktopImageURL(for: screen), current.isFileURL,
              let target = pairedImage(for: current, dark: mode == "true") else { continue }
        try workspace.setDesktopImageURL(target, for: screen,
            options: workspace.desktopImageOptions(for: screen) ?? [:])
        if screen == main { wallpaper = target }
    }
}
guard let url = wallpaper, url.isFileURL else { exit(1) }
print(url.path)
