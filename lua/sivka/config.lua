local M = {}

---Unset numbers are not passed to sivka, so its own defaults apply.
---@class sivka.config.Daemon
---@field path? string A sivka binary of the user's own; unset means ours from `:Sivka install`.
---@field detached boolean Whether the daemon outlives the Neovim that launched it.
---@field log_file? string
---@field thread_number? integer
---@field task_buffer_size? integer Lines of output kept per running task.
---@field graceful_period? integer Seconds a task gets to exit before it is killed at shutdown.
---@field shutdown_period? integer Seconds the daemon idles, with no tasks and no clients, before exiting.
---@field finished_tasks_capacity? integer
---@field socket sivka.SocketScheme|fun(): string Which daemon to talk to.

---@class sivka.Config
---@field daemon sivka.config.Daemon

---@class sivka.opts.Daemon
---@field path? string
---@field detached? boolean
---@field log_file? string
---@field thread_number? integer
---@field task_buffer_size? integer
---@field graceful_period? integer
---@field shutdown_period? integer
---@field finished_tasks_capacity? integer
---@field socket? sivka.SocketScheme|fun(): string

---What `setup` takes: any part of `sivka.Config`.
---@class sivka.Opts
---@field daemon? sivka.opts.Daemon

---@type sivka.Config
M.default = {
  daemon = {
    -- path = "~/.cargo/bin/sivka", -- your own sivka; unset uses the one `:Sivka install` builds

    -- Which daemon to talk to:
    --   "global"        -- one for every Neovim
    --   "nvim_instance" -- one per Neovim
    --   "pwd"           -- one per working directory
    --   "project"       -- one per version control root above it
    --   function() return "/path/to.sock" end -- your own
    socket = "project",

    detached = true,

    -- log_file = "/tmp/sivka.log", -- unset: no log

    -- Unset: sivka's own default, shown here.
    -- thread_number = 4,
    -- task_buffer_size = 10000, -- lines
    -- graceful_period = 5, -- seconds
    -- shutdown_period = 600, -- seconds; sivka's default is to never shut down
    -- finished_tasks_capacity = 100,
  },
}

---@type sivka.Config
M.current = vim.deepcopy(M.default)

---@param min integer
---@return fun(value: any): boolean
local function integer_from(min)
  return function(value)
    return type(value) == "number" and value >= min and value % 1 == 0
  end
end

---@param opts? sivka.Opts
M.setup = function(opts)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  vim.validate("opts.daemon", opts.daemon, "table", true)
  local daemon = opts.daemon or {}
  vim.validate("opts.daemon.path", daemon.path, "string", true)
  vim.validate("opts.daemon.socket", daemon.socket, function(value)
    -- Required here, not at the top: socket.lua requires this module.
    return type(value) == "function" or require("sivka.socket").is_scheme(value)
  end, true, '"global", "nvim_instance", "pwd", "project" or a function')
  vim.validate("opts.daemon.detached", daemon.detached, "boolean", true)
  vim.validate("opts.daemon.log_file", daemon.log_file, "string", true)
  for _, key in ipairs({ "thread_number", "shutdown_period" }) do
    vim.validate("opts.daemon." .. key, daemon[key], integer_from(1), true, "positive integer")
  end
  for _, key in ipairs({ "task_buffer_size", "graceful_period", "finished_tasks_capacity" }) do
    vim.validate("opts.daemon." .. key, daemon[key], integer_from(0), true, "integer >= 0")
  end

  M.current = vim.tbl_deep_extend("force", vim.deepcopy(M.default), opts)
end

return M
