local cache = (vim.env.XDG_CACHE_HOME or (vim.env.HOME .. "/Library/Caches")) .. "/sketchybar-theme"
local active_mode

local function update()
  local appearance = vim.fn.system({ "defaults", "read", "-g", "AppleInterfaceStyle" })
  local dark = appearance:match("Dark") ~= nil
  local mode = dark and "dark" or "light"
  if active_mode ~= mode or vim.o.background ~= mode then
    -- Shine forces a light background, even when selected in dark mode.
    vim.g.colors_name = nil
    vim.o.background = mode
    vim.cmd.colorscheme(dark and "default" or "shine")
    active_mode = mode
  end

  -- Ghostty's two palettes already contain contrast-adjusted SketchyBar accents.
  local base = dark and "#181b20" or "#f6f8fc"
  local accent = dark and "#94caff" or "#245d88"
  local file = io.open(cache .. "/ghostty-" .. mode .. ".conf")
  if file then
    for line in file:lines() do
      base = line:match("^background = (#%x%x%x%x%x%x)$") or base
      accent = line:match("^cursor%-color = (#%x%x%x%x%x%x)$") or accent
    end
    file:close()
  end

  local tint = "#"
  for i = 2, 6, 2 do
    local a = tonumber(base:sub(i, i + 1), 16)
    local b = tonumber(accent:sub(i, i + 1), 16)
    tint = tint .. string.format("%02x", math.floor(a * 0.86 + b * 0.14 + 0.5))
  end

  local hl = vim.api.nvim_set_hl
  for _, group in ipairs({
    "Normal", "NormalNC", "EndOfBuffer", "NormalFloat", "FloatBorder", "SignColumn",
    "StatusLine", "StatusLineNC", "TabLine", "TabLineSel", "ColorColumn",
  }) do
    hl(0, group, { bg = "none" })
  end
  hl(0, "TabLineFill", { fg = "#767676" })
  hl(0, "CursorLine", { bg = tint })
  hl(0, "CursorLineNr", { bg = tint, fg = accent, bold = true })
end

update()
vim.api.nvim_create_autocmd("FocusGained", {
  group = vim.api.nvim_create_augroup("WallpaperTheme", { clear = true }),
  callback = update,
})

-- The generator atomically replaces ghostty.conf after writing both palettes.
local watcher = vim.uv.new_fs_event()
if watcher then
  watcher:start(cache, {}, function(err, name)
    if not err and name == "ghostty.conf" then vim.schedule(update) end
  end)
end
