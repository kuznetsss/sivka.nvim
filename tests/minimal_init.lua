-- The runtimepath gets this plugin and mini.nvim and nothing else, so a test
-- failure is always about this code rather than an interaction with some other
-- plugin.

---@param s string
local fatal = function(s)
  vim.notify(s, vim.log.levels.ERROR)
  vim.cmd("cquit 1")
end

local cwd, err = vim.uv.cwd()
if not cwd then
  return fatal("Couldn't get cwd(): " .. err)
end
local mini = os.getenv("MINI_NVIM")
if not mini or mini == "" then
  return fatal("MINI_NVIM is unset. Enter the nix devshell first (direnv allow, or nix develop).")
end
vim.opt.runtimepath:append(cwd)
vim.opt.runtimepath:append(mini)

require("mini.test").setup()
