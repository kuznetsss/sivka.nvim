local install = require("sivka.install")
local log = require("sivka.log")

---@class sivka.command.Install : sivka.Subcommand
local M = {}

M.desc = "Build the sivka daemon with cargo; ! to rebuild an installed one"

---@class sivka.command.install.Opts
---@field force? boolean Build even when sivka is already installed.

---Two installs at once would race: cargo builds both into the same `--root`.
---@type vim.async.Task?
local current

---@async
---@param force boolean
---@return boolean ok
---@return string? err
local function install_and_report(force)
  if not force and install.version_of(install.bin_path()) == install.VERSION then
    log.info(
      ("sivka %s is already installed at %s; `:Sivka! install` to rebuild"):format(
        install.VERSION,
        install.bin_path()
      )
    )
    return true, nil
  end

  log.info(("building sivka %s with cargo; this takes a few minutes"):format(install.VERSION))
  local ok, err = install.run()
  if ok then
    log.info(("installed sivka %s to %s"):format(install.VERSION, install.bin_path()))
  else
    log.error(("install failed: %s"):format(tostring(err)))
  end
  return ok, err
end

---Starts an install, or returns the one already running. Closing the returned
---task stops cargo.
---@param opts? sivka.command.install.Opts
---@return vim.async.Task
M.run = function(opts)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  vim.validate("opts.force", opts.force, "boolean", true)

  if current and not current:completed() then
    log.warn("an install is already running")
    return current
  end

  local force = opts.force == true
  current = vim.async.run(
    ---@async
    ---@return boolean ok
    ---@return string? err
    function()
      return install_and_report(force)
    end
  )
  return current
end

M.impl = function(args, bang)
  if #args > 0 then
    log.error("install takes no arguments")
    return
  end
  M.run({ force = bang })
end

return M
