local config = require("sivka.config")

---The public Lua API: one function per `:Sivka` subcommand, taking the same
---arguments the command line takes as a table. `:Sivka! output position=right`
---is `require("sivka").output({ position = "right", force = true })`, and a
---bang is always `force`.
---
---Each is a forwarder that requires its module when called rather than when
---this one loads: `setup` runs at startup, and pulling the subcommand registry
---in here would drag every command's dependencies -- the client, the pickers,
---the form, the installer -- into every launch.
local M = {}

---@param opts? sivka.Opts
M.setup = function(opts)
  config.setup(opts)
end

---@param opts? sivka.command.install.Opts
---@return vim.async.Task
M.install = function(opts)
  return require("sivka.command.install").run(opts)
end

return M
