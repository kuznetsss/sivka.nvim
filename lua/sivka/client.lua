local daemon = require("sivka.daemon")
local install = require("sivka.install")
local socket = require("sivka.socket")

local M = {}

local CLIENT_NAME = "sivka.nvim"
local CLIENT_VERSION = "0.2.0"

-- `daemon.ensure` has already seen the daemon listening, and a live one answers
-- `hello` at once; this only has to cover a very slow machine.
local HELLO_TIMEOUT_MS = 5000

---Codes a `sivka.RpcError` can carry.
M.errors = {
  INVALID_WORKING_DIR = 1,
  -- Reserved: sivka 0.3.0 runs tasks on pipes and never returns it.
  PTY_FAILED = 2,
  SPAWN_FAILED = 3,
  WRITE_FAILED = 4,
  EXITED = 5,
  SIGNAL_FAILED = 6,
  NOT_FOUND = 7,
  SHUTTING_DOWN = 8,
  -- Not sivka's: JSON-RPC leaves -32000 to -32099 to the implementation.
  CONNECTION_CLOSED = -32000,
}

---@class sivka.RpcError
---@field code integer
---@field message string
---@field data? any

---@param err sivka.RpcError
---@return string
M.describe_error = function(err)
  -- sivka puts the specifics, such as the OS error, in `data`; `message` alone
  -- only names the kind of error.
  if err.data == nil or err.data == vim.NIL then
    return err.message
  end
  return ("%s: %s"):format(err.message, tostring(err.data))
end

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
    code = M.errors.CONNECTION_CLOSED,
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
      -- Recorded now rather than scheduled, so the label does not rely on libuv
      -- reading the EOF behind it in a later loop iteration.
      if method == "shutting_down" then
        self.close_reason = self.close_reason or "daemon shut down"
      end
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
    return "sivka rejected hello: " .. M.describe_error(rpc_err)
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

---Only live clients: each removes itself in its on_close.
---@type table<string, sivka.Client>
local clients = {}

---Connection attempts in flight, shared by every `get` for the same socket.
---@type table<string, vim.async.Task>
local connecting = {}

---A connected client for `socket_path`, reusing one when there is one.
---@async
---@param socket_path? string Unset means `socket.path()`.
---@return sivka.Client? client
---@return string? err
M.get = function(socket_path)
  vim.validate("socket_path", socket_path, "string", true)
  if not socket_path then
    local err
    socket_path, err = socket.path()
    if not socket_path then
      return nil, err
    end
  end
  ---@cast socket_path string

  -- on_close is scheduled, so a client can be closing before it has left.
  local cached = clients[socket_path]
  if cached and cached:is_connected() then
    return cached, nil
  end

  local task = connecting[socket_path]
  if not task then
    ---@async
    ---@return sivka.Client? client
    ---@return string? err
    local function attempt()
      local c, err = M.connect(socket_path, function(closed)
        if clients[socket_path] == closed then
          clients[socket_path] = nil
        end
      end)
      connecting[socket_path] = nil
      clients[socket_path] = c
      return c, err
    end
    -- Detached, so closing the caller that started it does not cancel the
    -- attempt the other callers are waiting on.
    task = vim.async.run(attempt):detach()
    connecting[socket_path] = task
  end
  local c, err = vim.async.await(task)
  local connected = c --[[@as sivka.Client?]]
  local message = err --[[@as string?]]
  return connected, message
end

---Disconnects every cached client.
M.reset = function()
  for _, c in pairs(clients) do
    c:disconnect()
  end
  clients = {}
end

return M
