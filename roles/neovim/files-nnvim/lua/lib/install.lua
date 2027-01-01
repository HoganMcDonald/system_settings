---Installs what nnvim otherwise fetches in the background on first open, and
---waits for it. Plugins are already in place by the time this runs, because
---`vim.pack.add` installs them during startup. Used by the neovim role:
---  nnvim --headless -c "lua require('lib.install').run()"
local M = {}

local TIMEOUT_MS = 15 * 60 * 1000

---@return string[] failures
---@return integer installed
local function install_parsers()
  local treesitter = require("nvim-treesitter")
  local parsers = require("lib.parsers")

  local function missing()
    local installed = treesitter.get_installed("parsers")
    return vim.tbl_filter(function(lang)
      return not vim.list_contains(installed, lang)
    end, parsers)
  end

  local before = missing()
  if #before > 0 then
    treesitter.install(before):wait(TIMEOUT_MS)
  end
  local after = missing()
  return vim.tbl_map(function(lang)
    return "parser " .. lang
  end, after), #before - #after
end

---mason-lspconfig skips `ensure_installed` when headless, so its list is
---installed here along with the other tools.
---@return string[] failures
---@return integer installed
local function install_mason_packages()
  local registry = require("mason-registry")
  registry.refresh()

  local names = vim.deepcopy(require("lib.mason_tools"))
  local to_package = require("mason-lspconfig").get_mappings().lspconfig_to_package
  for _, server in ipairs(require("mason-lspconfig.settings").current.ensure_installed) do
    table.insert(names, to_package[server] or server)
  end

  local failures, pending = {}, {}
  for _, name in ipairs(names) do
    local ok, package = pcall(registry.get_package, name)
    if not ok then
      table.insert(failures, "mason " .. name .. " (unknown package)")
    elseif not package:is_installed() then
      pending[name] = package
      if not package:is_installing() then
        package:install()
      end
    end
  end

  vim.wait(TIMEOUT_MS, function()
    return vim.iter(pending):all(function(_, package)
      return not package:is_installing()
    end)
  end, 200)

  local installed = 0
  for name, package in pairs(pending) do
    if package:is_installed() then
      installed = installed + 1
    else
      table.insert(failures, "mason " .. name)
    end
  end
  return failures, installed
end

---Exits Neovim: 0 when everything is installed, 1 otherwise.
function M.run()
  local ok, err = pcall(function()
    local parser_failures, parsers = install_parsers()
    local mason_failures, packages = install_mason_packages()
    io.stdout:write(("\ninstalled=%d\n"):format(parsers + packages))
    local failures = vim.list_extend(parser_failures, mason_failures)
    if #failures > 0 then
      error("not installed: " .. table.concat(failures, ", "), 0)
    end
  end)
  if not ok then
    io.stderr:write("\n" .. tostring(err) .. "\n")
    vim.cmd.cquit()
  end
  vim.cmd("qall!")
end

return M
