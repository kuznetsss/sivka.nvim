local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local config = require("sivka.config")
local daemon = require("sivka.daemon")
local install = require("sivka.install")

local T = new_set({
  hooks = {
    pre_case = function()
      config.current = vim.deepcopy(config.default)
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

T["argv()"]["keeps a socket path starting with - after --"] = function()
  local argv = daemon.argv("-x.sock")

  eq(vim.list_slice(argv, #argv - 1), { "--", "-x.sock" })
end

return T
