local M = {}

M.default = {}

M.current = vim.deepcopy(M.default)

---@param opts table|nil
M.setup = function(opts)
  M.current = vim.deepcopy(opts or {})
end

return M
