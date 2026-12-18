local log = require("sivka.log")

---The `:Sivka` subcommand registry, dispatch, and completion. Each subcommand
---lives in its own module beside this one and returns a `sivka.Subcommand`;
---nothing here knows what any of them do.
local M = {}

---A single `:Sivka` subcommand.
---@class sivka.Subcommand
---@field impl fun(args: string[], bang: boolean) Runs the subcommand. `args` excludes the subcommand name.
---@field desc string One-line description, shown when the user gets it wrong.
---@field complete? fun(arg_lead: string): string[] Optional completion for this subcommand's own arguments.

---@type table<string, sivka.Subcommand>
M.subcommands = {
  install = require("sivka.command.install"),
  list_tasks = require("sivka.command.list_tasks"),
  output = require("sivka.command.output"),
  repeat_task = require("sivka.command.repeat_task"),
  send_input = require("sivka.command.send_input"),
  send_signal = require("sivka.command.send_signal"),
  shutdown = require("sivka.command.shutdown"),
  start_task = require("sivka.command.start_task"),
}

---Older spellings that still dispatch, but are not offered or listed. `repeat`
---cannot be the canonical name: `require("sivka").repeat()` is a syntax error,
---because `repeat` is a Lua keyword.
---@type table<string, string>
M.aliases = { ["repeat"] = "repeat_task" }

---Subcommand names, sorted so completion order is stable. Aliases are left out:
---they are for command lines already written, not for new ones.
---@return string[]
M.names = function()
  local names = vim.tbl_keys(M.subcommands)
  table.sort(names)
  return names
end

---Entry point for `:Sivka`.
---@param opts table Command arguments, as passed by nvim_create_user_command.
M.run = function(opts)
  local fargs = opts.fargs
  local name = fargs[1]

  if not name then
    log.error("expected a subcommand, one of: " .. table.concat(M.names(), ", "))
    return
  end

  local subcommand = M.subcommands[M.aliases[name] or name]
  if not subcommand then
    log.error(
      ("unknown subcommand `%s`, expected one of: %s"):format(name, table.concat(M.names(), ", "))
    )
    return
  end

  subcommand.impl(vim.list_slice(fargs, 2), opts.bang)
end

---Completion for `:Sivka`.
---@param arg_lead string The partial word currently being completed.
---@param cmd_line string The whole command line as typed so far.
---@return string[]
M.complete = function(arg_lead, cmd_line, _cursor_pos)
  -- Trailing whitespace means the subcommand name is finished, so what is being
  -- completed now is its arguments.
  local settled = cmd_line:match("^%s*Sivka%s+(%S+)%s")

  if settled then
    local subcommand = M.subcommands[M.aliases[settled] or settled]
    if subcommand and subcommand.complete then
      return subcommand.complete(arg_lead)
    end
    return {}
  end

  return vim.tbl_filter(function(name)
    return vim.startswith(name, arg_lead)
  end, M.names())
end

return M
