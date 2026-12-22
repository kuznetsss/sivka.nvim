local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local client = require("sivka.client")
local config = require("sivka.config")

---Every socket a test used, so `post_case` can stop whatever daemon is there.
local sockets = {}

---@return string
local function new_socket()
  local path = vim.fn.tempname() .. ".sock"
  table.insert(sockets, path)
  return path
end

---@type { close: fun() }[]
local fakes = {}

---A server on `socket_path` that answers `hello` with `version`, or never
---answers when `version` is nil, and ignores every other request.
---@param socket_path string
---@param version? string
---@return { close: fun(), drop_clients: fun() }
local function fake_daemon(socket_path, version)
  local server = assert(vim.uv.new_pipe(false))
  assert(server:bind(socket_path))
  local conns = {}
  server:listen(8, function()
    local conn = assert(vim.uv.new_pipe(false))
    server:accept(conn)
    table.insert(conns, conn)
    conn:read_start(function(_, data)
      if version and data and data:find('"hello"', 1, true) then
        local body = ('{"jsonrpc":"2.0","id":1,"result":{"server_version":"%s"}}'):format(version)
        conn:write(("Content-Length: %d\r\n\r\n%s"):format(#body, body))
      end
    end)
  end)

  local function drop_clients()
    for _, conn in ipairs(conns) do
      if not conn:is_closing() then
        conn:close()
      end
    end
  end
  local fake = {
    drop_clients = drop_clients,
    close = function()
      drop_clients()
      if not server:is_closing() then
        server:close()
      end
    end,
  }
  table.insert(fakes, fake)
  return fake
end

---Runs `fn` as a task and waits for it.
---@param fn async fun(): ...
---@return any ...
local function run(fn)
  return vim.async.run(fn):wait(10000)
end

---@param socket_path string
---@param on_close? fun(client: sivka.Client, reason: string)
---@return sivka.Client? client, string? err
local function connect(socket_path, on_close)
  return run(function()
    return client.connect(socket_path, on_close)
  end)
end

---@param socket_path string
---@return sivka.Client
local function connect_ok(socket_path)
  local c, err = connect(socket_path)
  if not c then
    error("expected a connected client, got: " .. tostring(err))
  end
  return c
end

---@param c sivka.Client
---@param method string
---@param params? table
local function request(c, method, params)
  return run(function()
    return c:request(method, params)
  end)
end

---@param socket_path? string
---@return sivka.Client? client, string? err
local function get(socket_path)
  return run(function()
    return client.get(socket_path)
  end)
end

---@param socket_path string
---@return integer
local function daemon_count(socket_path)
  local out = vim.system({ "pgrep", "-f", socket_path }, { text = true }):wait().stdout or ""
  return #vim.split(vim.trim(out), "\n", { trimempty = true })
end

---tostring() so a nil message fails the assertion instead of raising.
local function expect_contains(text, fragment)
  eq(tostring(text):find(fragment, 1, true) ~= nil, true)
end

local T = new_set({
  hooks = {
    pre_case = function()
      config.current = vim.deepcopy(config.default)
    end,
    post_case = function()
      client.reset()
      for _, fake in ipairs(fakes) do
        fake.close()
      end
      fakes = {}
      for _, path in ipairs(sockets) do
        vim.system({ "pkill", "-f", path }):wait()
      end
      sockets = {}
    end,
  },
})

T["connect()"] = new_set()

T["connect()"]["launches sivka and reports its version"] = function()
  local c = connect_ok(new_socket())

  eq(c:is_connected(), true)
  eq(c.server_version:match("^0%.3%.") ~= nil, true)
  c:disconnect()
end

T["connect()"]["passes on the daemon's error"] = function()
  config.setup({ daemon = { path = "/nonexistent/sivka" } })

  local c, err = connect(new_socket())

  eq(c, nil)
  expect_contains(err, "daemon.path /nonexistent/sivka cannot report its version")
end

T["connect()"]["refuses a daemon of an unsupported version"] = function()
  local socket = new_socket()
  fake_daemon(socket, "0.4.0")

  local c, err = connect(socket)

  eq(c, nil)
  expect_contains(err, "is sivka 0.4.0, this client needs ^0.3.0")
end

T["connect()"]["gives up on a daemon that never answers hello"] = function()
  local socket = new_socket()
  fake_daemon(socket, nil)

  local c, err = connect(socket)

  eq(c, nil)
  expect_contains(err, "did not answer hello within")
end

T["Client"] = new_set()

T["Client"]["round-trips a request"] = function()
  local c = connect_ok(new_socket())

  local result, err = request(c, "task.list")
  c:disconnect()

  eq(err, nil)
  eq(type(result.tasks), "table")
end

T["Client"]["returns the daemon's error"] = function()
  local c = connect_ok(new_socket())

  local result, err = request(c, "task.info", { task_id = 12345 })
  c:disconnect()

  eq(result, nil)
  eq((err or {}).code, client.errors.NOT_FOUND)
end

T["Client"]["refuses a request on a closed connection"] = function()
  local c = connect_ok(new_socket())
  c:disconnect()

  local result, err = request(c, "task.list")

  eq(result, nil)
  eq(err, { code = client.errors.CONNECTION_CLOSED, message = "connection closed: closed locally" })
end

T["Client"]["settles a pending request when the connection drops"] = function()
  local socket = new_socket()
  local fake = fake_daemon(socket, "0.3.0")
  local c = connect_ok(socket)

  local task = vim.async.run(function()
    return c:request("task.list")
  end)
  vim.wait(100)
  fake.drop_clients()
  local result, err = task:wait(5000)

  eq(result, nil)
  eq(
    err,
    { code = client.errors.CONNECTION_CLOSED, message = "connection closed: connection lost" }
  )
end

T["Client"]["labels a deliberate daemon shutdown"] = function()
  local c = connect_ok(new_socket())

  request(c, "shutdown")
  vim.wait(5000, function()
    return not c:is_connected()
  end)

  eq(c.close_reason, "daemon shut down")
end

T["Client"]["labels a lost connection"] = function()
  local socket = new_socket()
  local c = connect_ok(socket)

  vim.system({ "pkill", "-KILL", "-f", socket }):wait()
  vim.wait(5000, function()
    return not c:is_connected()
  end)

  eq(c.close_reason, "connection lost")
end

T["Client"]["disconnect is idempotent"] = function()
  local c = connect_ok(new_socket())

  c:disconnect()
  c:disconnect()

  eq(c:is_connected(), false)
  eq(c.close_reason, "closed locally")
end

T["Client"]["calls on_close once, with the reason"] = function()
  local socket = new_socket()
  local calls = {}
  local c = assert(connect(socket, function(_, reason)
    table.insert(calls, reason)
  end))

  vim.system({ "pkill", "-KILL", "-f", socket }):wait()
  vim.wait(5000, function()
    return #calls > 0
  end)
  c:disconnect()
  vim.wait(50)

  eq(calls, { "connection lost" })
end

T["on()"] = new_set()

---Starts a task that exits at once, so a `task.exit` follows.
---@param c sivka.Client
local function start_quick_task(c)
  local result, err = request(c, "task.start", { executable = "true" })
  eq(err, nil)
  return result.task_id
end

T["on()"]["delivers a notification to every listener, in order"] = function()
  local c = connect_ok(new_socket())
  local seen = {}
  c:on("task.exit", function()
    table.insert(seen, "first")
  end)
  c:on("task.exit", function()
    table.insert(seen, "second")
  end)

  start_quick_task(c)
  vim.wait(5000, function()
    return #seen >= 2
  end)
  c:disconnect()

  eq(seen, { "first", "second" })
end

T["on()"]["runs listeners on the main loop"] = function()
  local c = connect_ok(new_socket())
  local fast
  c:on("task.exit", function()
    fast = vim.in_fast_event()
  end)

  start_quick_task(c)
  vim.wait(5000, function()
    return fast ~= nil
  end)
  c:disconnect()

  eq(fast, false)
end

T["on()"]["stops delivering to a listener that detached"] = function()
  local c = connect_ok(new_socket())
  local kept, detached = 0, 0
  c:on("task.exit", function()
    kept = kept + 1
  end)
  local detach = c:on("task.exit", function()
    detached = detached + 1
  end)
  detach()
  detach()

  start_quick_task(c)
  vim.wait(5000, function()
    return kept > 0
  end)
  c:disconnect()

  eq({ kept, detached }, { 1, 0 })
end

T["on()"]["runs the listeners behind one that detaches itself"] = function()
  local c = connect_ok(new_socket())
  local seen = {}
  local detach
  detach = c:on("task.exit", function()
    table.insert(seen, "first")
    detach()
  end)
  c:on("task.exit", function()
    table.insert(seen, "second")
  end)

  start_quick_task(c)
  vim.wait(5000, function()
    return #seen >= 2
  end)
  c:disconnect()

  eq(seen, { "first", "second" })
end

T["describe_error()"] = new_set()

T["describe_error()"]["adds data to the message"] = function()
  eq(
    client.describe_error({ code = 3, message = "Error starting child process", data = "ENOENT" }),
    "Error starting child process: ENOENT"
  )
end

T["describe_error()"]["is the message alone without data"] = function()
  eq(client.describe_error({ code = 7, message = "Task not found" }), "Task not found")
  eq(
    client.describe_error({ code = 7, message = "Task not found", data = vim.NIL }),
    "Task not found"
  )
end

T["describe_error()"]["matches what sivka sends"] = function()
  local c = connect_ok(new_socket())

  local _, err = request(c, "task.start", { executable = "/nonexistent/program" })
  c:disconnect()

  eq((err or {}).code, client.errors.SPAWN_FAILED)
  expect_contains(client.describe_error(err), "Error starting child process: ")
end

T["get()"] = new_set()

T["get()"]["reuses the client it connected"] = function()
  local socket = new_socket()

  local first = get(socket)
  local second = get(socket)

  eq(first ~= nil, true)
  eq(first, second)
end

T["get()"]["shares one connection attempt between concurrent callers"] = function()
  local socket = new_socket()
  local function getter()
    return client.get(socket)
  end

  local a, b = vim.async.run(getter), vim.async.run(getter)
  local first, second = a:wait(10000), b:wait(10000)

  eq(first ~= nil, true)
  eq(first, second)
  eq(daemon_count(socket), 1)
end

T["get()"]["keeps connecting when the caller that started it is closed"] = function()
  local socket = new_socket()
  local function getter()
    return client.get(socket)
  end

  local starter, waiter = vim.async.run(getter), vim.async.run(getter)
  starter:close()
  local c, err = waiter:wait(10000)
  local connected = c --[[@as sivka.Client?]]

  eq(err, nil)
  eq(connected ~= nil and connected:is_connected(), true)
end

T["get()"]["reconnects when the cached client was disconnected"] = function()
  local socket = new_socket()
  local first = assert(get(socket))
  first:disconnect()

  local second = get(socket)

  eq(second ~= nil and second:is_connected(), true)
  MiniTest.expect.no_equality(first, second)
end

T["get()"]["reconnects after the daemon is killed"] = function()
  local socket = new_socket()
  local first = assert(get(socket))
  vim.system({ "pkill", "-KILL", "-f", socket }):wait()
  vim.wait(5000, function()
    return not first:is_connected()
  end)

  local second = get(socket)

  eq(second ~= nil and second:is_connected(), true)
  MiniTest.expect.no_equality(first, second)
end

T["get()"]["keeps one client per socket"] = function()
  local first = assert(get(new_socket()))
  local second = assert(get(new_socket()))

  MiniTest.expect.no_equality(first, second)
  eq({ first:is_connected(), second:is_connected() }, { true, true })
end

T["get()"]["does not cache a failure"] = function()
  local socket = new_socket()
  config.setup({ daemon = { path = "/nonexistent/sivka" } })
  local first, err = get(socket)
  eq(first, nil)
  expect_contains(err, "/nonexistent/sivka")

  config.current = vim.deepcopy(config.default)
  local second = get(socket)

  eq(second ~= nil and second:is_connected(), true)
end

T["get()"]["asks socket.path() when no socket is given"] = function()
  local socket = new_socket()
  config.setup({
    daemon = {
      socket = function()
        return socket
      end,
    },
  })

  local c = get()

  eq(c ~= nil and c.socket_path, socket)
end

T["get()"]["passes on socket.path()'s error"] = function()
  config.setup({
    daemon = {
      socket = function()
        return "/tmp/" .. string.rep("x", 120) .. ".sock"
      end,
    },
  })

  local c, err = get()

  eq(c, nil)
  expect_contains(err, "the limit is 103")
end

T["reset()"] = new_set()

T["reset()"]["disconnects every client"] = function()
  local first = assert(get(new_socket()))
  local second = assert(get(new_socket()))

  client.reset()

  eq({ first:is_connected(), second:is_connected() }, { false, false })
end

return T
