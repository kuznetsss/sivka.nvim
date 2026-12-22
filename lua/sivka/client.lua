local daemon = require("sivka.daemon")
local install = require("sivka.install")

local M = {}

local CLIENT_NAME = "sivka.nvim"
local CLIENT_VERSION = "0.1.0"

-- `daemon.ensure` has already seen the daemon listening, and a live one answers
-- `hello` at once; this only has to cover a very slow machine.
local HELLO_TIMEOUT_MS = 5000

---Not a sivka code: JSON-RPC leaves -32000 to -32099 to the implementation.
M.CONNECTION_CLOSED = -32000

---@class sivka.RpcError
---@field code integer
---@field message string
---@field data? any

---@class sivka.Client
---@field socket_path string
---@field server_version string
---@field close_reason? string nil while the connection is open.
---@field package rpc vim.lsp.rpc.Client
---@field package listeners table<string, fun(params: any)[]>
---@field package pending table<fun(result: any, err: sivka.RpcError?), true>
---@field package on_close? fun(client: sivka.Client, reason: string)
local Client = {}
Client.__index = Client

---@return boolean
function Client:is_connected()
  return not self.rpc.is_closing()
end

---@return sivka.RpcError
function Client:closed_error()
  return {
    code = M.CONNECTION_CLOSED,
    message = "connection closed: " .. (self.close_reason or "unknown reason"),
  }
end

---@async
---@param method string
---@param params? table
---@return any result
---@return sivka.RpcError? err
function Client:request(method, params)
  if not self:is_connected() then
    return nil, self:closed_error()
  end
  return vim.async.await(function(callback)
    -- vim.lsp.rpc drops its pending callbacks when the connection closes, so
    -- on_exit settles whatever is left here.
    local function settle(result, err)
      if self.pending[settle] then
        self.pending[settle] = nil
        callback(result, err)
      end
    end
    self.pending[settle] = true
    self.rpc.request(method, params, function(err, result)
      settle(result, err)
    end)
  end)
end

---Listeners run on the main loop, in the order they were added.
---@param method string A notification, e.g. "task.exit".
---@param handler fun(params: any)
---@return fun() detach Safe to call more than once.
function Client:on(method, handler)
  vim.validate("handler", handler, "callable")
  local listeners = self.listeners[method] or {}
  self.listeners[method] = listeners
  table.insert(listeners, handler)

  return function()
    for i, listener in ipairs(listeners) do
      if listener == handler then
        table.remove(listeners, i)
        return
      end
    end
  end
end

function Client:disconnect()
  self.close_reason = self.close_reason or "closed locally"
  self.rpc.terminate()
end

---vim.lsp.rpc calls both straight from the libuv read callback, a fast-event
---context; scheduling also keeps them in the order the messages arrived.
---@param self sivka.Client
---@return vim.lsp.rpc.Dispatchers
local function dispatchers(self)
  return {
    notification = function(method, params)
      vim.schedule(function()
        -- Over a copy: a listener may detach itself, or another, while it runs.
        for _, listener in ipairs(vim.list_slice(self.listeners[method] or {})) do
          listener(params)
        end
      end)
    end,
    -- Every ending goes through here: our disconnect, EOF from the daemon, a
    -- failed connect, a message that cannot be parsed.
    on_exit = function()
      self.close_reason = self.close_reason or "connection lost"
      vim.schedule(function()
        for settle in pairs(self.pending) do
          settle(nil, self:closed_error())
        end
        if self.on_close then
          self.on_close(self, self.close_reason)
        end
      end)
    end,
  }
end

---@async
---@param self sivka.Client
---@return string? err
local function hello(self)
  local task = vim.async.run(
    ---@async
    ---@return any result
    ---@return sivka.RpcError? err
    function()
      return self:request("hello", { client_name = CLIENT_NAME, client_version = CLIENT_VERSION })
    end
  )
  local ok, result, rpc_err = pcall(vim.async.timeout, HELLO_TIMEOUT_MS, task)
  if not ok then
    if result == "timeout" then
      return ("sivka did not answer hello within %d ms"):format(HELLO_TIMEOUT_MS)
    end
    return tostring(result)
  end
  if rpc_err then
    return "sivka rejected hello: " .. vim.inspect(rpc_err)
  end

  -- The only check that covers a daemon somebody else started on the socket.
  ---@type { server_version: any }
  local reply = type(result) == "table" and result or {}
  local version = reply.server_version
  if type(version) ~= "string" or not install.is_supported(version) then
    return ("the daemon on %s is sivka %s, this client needs ^%s"):format(
      self.socket_path,
      tostring(version),
      install.VERSION
    )
  end
  self.server_version = version
  return nil
end

---Connects to the daemon on `socket_path`, launching one if none is running.
---`on_close` is taken here, not set afterwards, so no connection can end before
---its owner is listening.
---@async
---@param socket_path string
---@param on_close? fun(client: sivka.Client, reason: string) Runs once, on the main loop.
---@return sivka.Client? client
---@return string? err
M.connect = function(socket_path, on_close)
  vim.validate("socket_path", socket_path, "string")
  vim.validate("on_close", on_close, "callable", true)

  local ok, err = daemon.ensure(socket_path)
  if not ok then
    return nil, err
  end

  local self = setmetatable({
    socket_path = socket_path,
    server_version = "",
    listeners = {},
    pending = {},
    on_close = on_close,
  }, Client)
  self.rpc = vim.lsp.rpc.connect(socket_path)(dispatchers(self))

  local hello_err = hello(self)
  if hello_err then
    self:disconnect()
    return nil, hello_err
  end
  return self, nil
end

return M
