local config = require("sivka.config")
local install = require("sivka.install")

local M = {}

---@alias sivka.ExeSource "config"|"installed"

---The sivka binary to launch: `daemon.path` when set, else ours. A `daemon.path`
---that does not run is still returned, so the failure names it rather than
---quietly launching a different binary.
---@return string exe
---@return sivka.ExeSource source
M.executable = function()
  local path = config.current.daemon.path
  if path then
    -- vim.system hands argv[0] to the OS untouched, so `~` and `$VAR` must be
    -- expanded here.
    return vim.fs.normalize(path), "config"
  end
  return install.bin_path(), "installed"
end

---@param socket_path string
---@return string[]
M.argv = function(socket_path)
  -- A detached daemon has no terminal, so console logging would go nowhere.
  return { M.executable(), "--quiet", "--", socket_path }
end

return M
