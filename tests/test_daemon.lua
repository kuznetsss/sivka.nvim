local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local config = require("sivka.config")
local daemon = require("sivka.daemon")
local install = require("sivka.install")

local temps = {}

---Every socket a test asked `ensure` for, so `post_case` can stop whatever
---daemon is listening there. Daemons are detached and outlive this Neovim.
local sockets = {}

---@return string
local function new_socket()
  local path = vim.fn.tempname() .. ".sock"
  table.insert(sockets, path)
  return path
end

---A stand-in for sivka that answers `--version` with `sivka <version>` and
---otherwise runs the shell lines in `body`.
---@param version string
---@param body string[]
---@return string path
local function fake_sivka(version, body)
  local path = vim.fn.tempname()
  vim.fn.writefile(
    vim.list_extend({
      "#!/bin/sh",
      ('[ "$1" = --version ] && { echo "sivka %s"; exit 0; }'):format(version),
    }, body),
    path
  )
  vim.fn.setfperm(path, "rwx------")
  table.insert(temps, path)
  return path
end

---@param socket_path string
local function ensure(socket_path)
  local task = vim.async.run(
    ---@async
    ---@return boolean ok
    ---@return string? err
    function()
      return daemon.ensure(socket_path)
    end
  )
  return task:wait(5000)
end

---@param signal string
---@param socket_path string
local function pkill(signal, socket_path)
  vim.system({ "pkill", "-" .. signal, "-f", socket_path }):wait()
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
      for _, path in ipairs(sockets) do
        pkill("TERM", path)
      end
      sockets = {}
    end,
    post_once = function()
      for _, path in ipairs(temps) do
        vim.fn.delete(path, "rf")
      end
    end,
  },
})

T["executable()"] = new_set()

T["executable()"]["is ours when daemon.path is unset"] = function()
  local exe, source = daemon.executable()

  eq(exe, install.bin_path())
  eq(source, "installed")
end

T["executable()"]["is daemon.path when set"] = function()
  config.setup({ daemon = { path = "/opt/sivka/bin/sivka" } })

  local exe, source = daemon.executable()

  eq(exe, "/opt/sivka/bin/sivka")
  eq(source, "config")
end

T["executable()"]["expands ~ and $VAR in daemon.path"] = function()
  config.setup({ daemon = { path = "~/$SIVKA_TEST_DIR/sivka" } })
  vim.env.SIVKA_TEST_DIR = "bin"

  local exe = daemon.executable()
  vim.env.SIVKA_TEST_DIR = nil

  eq(exe, vim.fs.joinpath(vim.env.HOME, "bin", "sivka"))
end

-- Falling back to ours would run a binary the user did not choose.
T["executable()"]["returns a daemon.path that does not exist"] = function()
  config.setup({ daemon = { path = "/nonexistent/sivka" } })

  local exe, source = daemon.executable()

  eq(exe, "/nonexistent/sivka")
  eq(source, "config")
end

T["argv()"] = new_set()

T["argv()"]["starts with the executable"] = function()
  config.setup({ daemon = { path = "/opt/sivka/bin/sivka" } })

  eq(daemon.argv("/tmp/x.sock")[1], "/opt/sivka/bin/sivka")
end

T["argv()"]["ends with -- and the socket path"] = function()
  local argv = daemon.argv("/tmp/x.sock")

  eq(vim.list_slice(argv, #argv - 1), { "--", "/tmp/x.sock" })
end

T["argv()"]["passes no tuning flags by default"] = function()
  local argv = daemon.argv("/tmp/x.sock")

  eq(vim.list_slice(argv, 2), { "--quiet", "--", "/tmp/x.sock" })
end

T["argv()"]["passes the options that are set as flags"] = function()
  config.setup({
    daemon = {
      thread_number = 2,
      task_buffer_size = 500,
      graceful_period = 0,
      shutdown_period = 600,
      finished_tasks_capacity = 10,
    },
  })

  eq(vim.list_slice(daemon.argv("/tmp/x.sock"), 2), {
    "--quiet",
    "--thread-number",
    "2",
    "--process-buffer-size",
    "500",
    "--graceful-period",
    "0",
    "--shutdown-period",
    "600",
    "--finished-tasks-capacity",
    "10",
    "--",
    "/tmp/x.sock",
  })
end

T["argv()"]["expands ~ in log_file"] = function()
  config.setup({ daemon = { log_file = "~/sivka.log" } })

  eq(vim.list_slice(daemon.argv("/tmp/x.sock"), 2, 4), {
    "--quiet",
    "--log-file",
    vim.fs.joinpath(vim.env.HOME, "sivka.log"),
  })
end

T["argv()"]["keeps a socket path starting with - after --"] = function()
  local argv = daemon.argv("-x.sock")

  eq(vim.list_slice(argv, #argv - 1), { "--", "-x.sock" })
end

T["ensure()"] = new_set()

T["ensure()"]["launches the installed sivka"] = function()
  local socket = new_socket()

  local ok, err = ensure(socket)

  eq({ ok, err }, { true, nil })
  eq((vim.uv.fs_stat(socket) or {}).type, "socket")
end

-- Catches a flag name sivka does not know, which argv() tests cannot.
T["ensure()"]["launches sivka with every option set"] = function()
  local log_file = vim.fn.tempname()
  table.insert(temps, log_file)
  config.setup({
    daemon = {
      log_file = log_file,
      thread_number = 2,
      task_buffer_size = 500,
      graceful_period = 1,
      shutdown_period = 600,
      finished_tasks_capacity = 10,
    },
  })

  eq({ ensure(new_socket()) }, { true, nil })
  eq(vim.uv.fs_stat(log_file) ~= nil, true)
end

T["ensure()"]["reuses a daemon already listening"] = function()
  local socket = new_socket()
  ensure(socket)
  -- Launching again would fail on this path.
  config.setup({ daemon = { path = "/nonexistent/sivka" } })

  eq({ ensure(socket) }, { true, nil })
end

T["ensure()"]["replaces a killed daemon's socket file"] = function()
  local socket = new_socket()
  ensure(socket)
  pkill("KILL", socket)
  vim.wait(1000, function()
    return vim.system({ "pgrep", "-f", socket }):wait().code ~= 0
  end)

  eq({ ensure(socket) }, { true, nil })
end

T["ensure()"]["refuses a daemon.path of an unsupported version"] = function()
  config.setup({ daemon = { path = fake_sivka("0.4.0", { "exit 1" }) } })

  local ok, err = ensure(new_socket())

  eq(ok, false)
  expect_contains(err, "is sivka 0.4.0, this client needs ^0.3.0")
  expect_contains(err, "unset daemon.path")
end

T["ensure()"]["says to install when ours is missing"] = function()
  local original = install.bin_path
  ---@diagnostic disable-next-line: duplicate-set-field
  install.bin_path = function()
    return "/nonexistent/sivka"
  end

  local ok, err = ensure(new_socket())
  install.bin_path = original

  eq(ok, false)
  expect_contains(err, "/nonexistent/sivka cannot report its version")
  expect_contains(err, "run `:Sivka install`")
end

T["ensure()"]["reports a daemon that dies at startup"] = function()
  config.setup({ daemon = { path = fake_sivka("0.3.0", { "echo boom >&2", "exit 3" }) } })

  local ok, err = ensure(new_socket())

  eq(ok, false)
  expect_contains(err, "sivka exited with code 3 at startup: boom")
end

T["ensure()"]["stops a daemon that never listens"] = function()
  local pidfile = vim.fn.tempname()
  table.insert(temps, pidfile)
  config.setup({
    daemon = {
      path = fake_sivka("0.3.0", {
        ("echo $$ > %s"):format(vim.fn.shellescape(pidfile)),
        "exec sleep 30",
      }),
    },
  })
  local socket = new_socket()

  local ok, err = ensure(socket)

  eq(ok, false)
  expect_contains(err, "did not listen on " .. socket)
  local pid = assert(tonumber(vim.fn.readfile(pidfile)[1]))
  eq(
    vim.wait(1000, function()
      return vim.uv.kill(pid, 0) ~= 0
    end),
    true
  )
end

return T
