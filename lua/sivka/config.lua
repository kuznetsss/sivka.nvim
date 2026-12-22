local M = {}

---@class sivka.config.Daemon
---@field path? string A sivka binary of the user's own; unset means ours from `:Sivka install`.

---@class sivka.Config
---@field daemon sivka.config.Daemon

---What `setup` takes: any part of `sivka.Config`.
---@class sivka.Opts
---@field daemon? sivka.config.Daemon

---@type sivka.Config
M.default = {
  daemon = {
    -- path = "~/.cargo/bin/sivka", -- your own sivka; unset uses the one `:Sivka install` builds
  },
}

---@type sivka.Config
M.current = vim.deepcopy(M.default)

---@param opts? sivka.Opts
M.setup = function(opts)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  vim.validate("opts.daemon", opts.daemon, "table", true)
  vim.validate("opts.daemon.path", (opts.daemon or {}).path, "string", true)

  M.current = vim.tbl_deep_extend("force", vim.deepcopy(M.default), opts)
end

return M
