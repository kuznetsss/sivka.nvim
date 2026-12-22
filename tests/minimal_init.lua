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

-- Integration tests launch the binary users get, so every run makes sure it is
-- there and of a supported version; this is a no-op once it is.
local INSTALL_TIMEOUT_MS = 20 * 60 * 1000
local task = require("sivka").install()
local finished, ok, install_err = task:pwait(INSTALL_TIMEOUT_MS)
-- Headless Neovim does not end its last message with a newline.
io.write("\n")
if not finished then
  task:close()
  return fatal("installing sivka did not finish: " .. tostring(ok))
end
if not ok then
  return fatal("installing sivka failed: " .. tostring(install_err))
end

require("mini.test").setup()
