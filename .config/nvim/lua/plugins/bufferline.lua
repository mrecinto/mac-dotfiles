return {
    {
        "akinsho/bufferline.nvim",
        version = "*",
        dependencies = {
            "nvim-tree/nvim-web-devicons",
        },
        config = function()
            require("bufferline").setup({
                highlights = function(defaults)
                    local transparent = {}
                    for name in pairs(defaults.highlights) do
                        transparent[name] = { bg = "NONE" }
                    end
                    return transparent
                end,
            })
        end,
    },
}
