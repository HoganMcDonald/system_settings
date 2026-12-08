local pack = require("lib.pack")

return {
  src = pack.github("rafi/packman.nvim"),
  dependencies = pack.github("folke/snacks.nvim"),
  cmd = "Packman",
  keys = {
    { "<leader>l", "<Plug>(Packman)", desc = "Plugins" },
  },
}
