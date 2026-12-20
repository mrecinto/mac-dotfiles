local M = {}

local function close_file()
    -- A blank scratch buffer is what remains after the last :bdelete.
    local buffers = vim.fn.getbufinfo({ buflisted = 1 })
    if #buffers ~= 1 or buffers[1].bufnr ~= vim.api.nvim_get_current_buf()
        or vim.bo.buftype ~= "" or buffers[1].name ~= "" or vim.bo.modified
        or buffers[1].linecount ~= 1 or vim.api.nvim_get_current_line() ~= "" then
        vim.cmd("confirm bdelete")
        return
    end

    local tty = vim.fn.systemlist({ "tmux", "display-message", "-p", "-t",
        vim.env.TMUX_PANE, "#{client_tty}" })[1]
    if not tty or not tty:match("^/dev/tty") then return end
    local result = vim.fn.system({ "osascript", "-e", [[
        on run argv
            if application "Ghostty" is not running then return false
            tell application "Ghostty"
                if not frontmost then return false
                set term to focused terminal of selected tab of front window
                if tty of term is not (item 1 of argv) then return false
                return perform action "close_window" on term
            end tell
        end run
    ]], tty })
    if vim.trim(result) ~= "true" then
        vim.notify("Could not match the focused Ghostty window", vim.log.levels.WARN)
    end
end

-- Ghostty owns Cmd+W by default. Override it only on the terminal
-- displaying this tmux pane, releasing it on pane changes and exit.
local function setup_close()
    if not vim.env.TMUX_PANE then return end
    local tty
    local function set_active(active, wait)
        if active then
            tty = vim.fn.systemlist({ "tmux", "display-message", "-p", "-t",
                vim.env.TMUX_PANE, "#{client_tty}" })[1]
        end
        if not tty or not tty:match("^/dev/tty") then return end
        local action = active and "activate_key_table:nvim-tmux" or "deactivate_key_table"
        local job = vim.system({ "osascript", "-e", [[
            on run argv
                if application "Ghostty" is not running then return
                tell application "Ghostty"
                    repeat with term in terminals
                        if tty of term is (item 1 of argv) then
                            return perform action (item 2 of argv) on term
                        end if
                    end repeat
                end tell
            end run
        ]], tty, action })
        if wait then job:wait(1000) end
        if not active then tty = nil end
    end
    local group = vim.api.nvim_create_augroup("GhosttyClose", { clear = true })
    vim.api.nvim_create_autocmd({ "FocusGained", "VimResume" }, {
        group = group, callback = function() set_active(true) end,
    })
    vim.api.nvim_create_autocmd({ "FocusLost", "VimLeavePre", "VimSuspend" }, {
        group = group, callback = function(ev) set_active(false, ev.event == "VimLeavePre") end,
    })
    local state = vim.fn.systemlist({ "tmux", "display-message", "-p", "-t",
        vim.env.TMUX_PANE, "#{window_active}#{pane_active}" })[1]
    if state == "11" then set_active(true) end
end

function M.setup()
    setup_close()
    local map = vim.keymap.set
    local modes = { "n", "i", "x" }
    local explorer = "<cmd>Neotree filesystem toggle float<CR>"
    map("n", "\\", explorer, { desc = "Toggle Neo-tree" })
    if vim.env.TMUX_PANE then
        map(modes, "<F12>w", close_file, { desc = "Close file or request Ghostty window close" })
    end
    map("n", "<C-h>", "<cmd>BufferLineCyclePrev<CR>")
    map("n", "<C-l>", "<cmd>BufferLineCycleNext<CR>")

    -- Ghostty encodes Cmd+1–9 and Cmd+; as F12 followed by the key.
    map(modes, "<F12>;", explorer, { desc = "Toggle filesystem (Cmd+;)" })
    for i = 1, 9 do
        local function select_tab()
            require("bufferline").go_to(i, true)
        end
        map("n", "<C-" .. i .. ">", select_tab)
        map(modes, "<F12>" .. i, select_tab, { desc = "Select file tab " .. i })
    end
end

return M
