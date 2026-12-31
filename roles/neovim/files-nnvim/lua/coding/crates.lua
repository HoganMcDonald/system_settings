local pack = require("lib.pack")

return {
  src = pack.github("saecki/crates.nvim"),
  version = vim.version.range("*"),
  event = { event = "BufRead", pattern = "Cargo.toml" },
  config = function()
    require("crates").setup({
      -- The in-process language server feeds blink completion, hover, and code
      -- actions (upgrade, update, toggle features) without extra keymaps.
      lsp = {
        enabled = true,
        actions = true,
        completion = true,
        hover = true,
      },
    })
  end,
}
