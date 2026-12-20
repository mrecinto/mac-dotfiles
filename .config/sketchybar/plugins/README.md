# AeroSpace and SketchyBar

Numbered tabs appear when occupied or visible. Drag a tab onto another to
preview the new numbers. Release to save the order or drag outside the strip
to cancel. Number shortcuts follow the new positions. AeroSpace keeps its
internal IDs so window layouts and workspace history stay intact.
Click + for the first unused number or drop a window on + to move it there.
Hover over ✦ for 55 ms to preview W/A/S/D/I/O. The star turns over 140 ms.
Leaving an unpinned preview closes it after 120 ms. Click ✦ to pin the row
across workspace changes and outside clicks. Click the toggle again to close it.
Clicking the same special letter again returns to
the original workspace. Middle-click a tab to review and confirm closing its
windows. The default is Cancel.

The bar groups native icons by app. Existing unread badges stay visible without
highlighting the tab. A new badge on the focused workspace pulses red once.
A new alert on another workspace pulses red once and
stays highlighted until you visit that workspace or the badge clears. Dock badges need Accessibility access and
are checked on the existing refresh cycle. If an app spans multiple workspaces,
only a window-specific title badge identifies the affected tab. Recognizable
notification banners without counts show a dot until the app gets focus.
Ghostty’s 🔔 title prefix identifies the exact workspace. For Codex, set
`notification_method = "bel"` and `notification_condition = "always"` under
`[tui]` in `~/.codex/config.toml`. The helper reads the title on bar events
and the five-second refresh. Notifications with no accessible source or badge may go undetected.

White speaker icons indicate Core Audio output. The collapsed ✦ collects alerts from
special tabs. For a shared playback process, the helper uses macOS Accessibility
when available to find windows with Pause and Mute controls in the same
player. Matches follow AeroSpace window IDs across title and workspace changes.
If macOS cannot provide a window ID, only a unique title qualifies. A missed
match gets one short retry while output continues. Stopping output clears the
speaker. Hidden tabs and custom players can lack accessible controls, and a
silent stream can still report active output.

The special row fades over roughly 80 ms and the bar slides over 180 ms.
The appearance button (sun in light mode, moon in dark mode) may request permission to control System Events.

| Shortcut | Action |
| --- | --- |
| ⌥; | Toggle the special workspace row |
| ⌥[ / ⌥] | Cycle occupied tabs on this monitor, including letters only when expanded |
| ⌥⇧[ / ⌥⇧] | Swap with the adjacent tab in the same group. Expand the row to swap letters. |
| ⌥N | First unused numbered workspace |
| ⌥F | AeroSpace fullscreen |
| ⌥Esc | Hide or restore the bar |
| ⌥⇧Tab | Pick a window across AeroSpace workspaces |
| ⌃⌥Tab | Mission Control |
| ⌃⌥⇧Q | Confirm closing the current workspace's windows |
| ⌥⇧P | Suspend or restore the main hotkeys for games |
| ⌥⇧R | Reload AeroSpace and SketchyBar |

The existing menu bridge batches workspace updates and redraws changed tabs.
A five-second fallback catches background changes. The cached Swift build
is refreshed on source changes. Run `sketchybar --reload` after editing.
