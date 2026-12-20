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

The bar groups native icons by app. Red badges come from window titles and
white speaker icons indicate Core Audio output. The collapsed ✦ collects alerts from
special tabs. For a shared playback process, the helper uses macOS Accessibility
when available to find windows with Pause and Mute controls in the same
player. For apps spanning multiple workspaces, only uniquely matched
workspaces show a speaker. Hidden tabs or custom players may lack a match. New unread badges pulse
once. The special row fades over roughly 80 ms and the bar slides over 180 ms.
The appearance button ◐ may request permission to control System Events.

| Shortcut | Action |
| --- | --- |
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
