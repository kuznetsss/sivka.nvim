local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local command = require("sivka.command")
local config = require("sivka.config")

-- A stand-in subcommand, so these cases cover the registry and not whichever
-- real subcommands happen to be in it.
local got

local T = new_set({
  hooks = {
    pre_case = function()
      got = nil
      config.current = vim.deepcopy(config.default)
      command.subcommands.fake = {
        desc = "A test double",
        impl = function(args, bang)
          got = { args = args, bang = bang }
        end,
        complete = function()
          return { "key=" }
        end,
      }
    end,
    post_case = function()
      command.subcommands.fake = nil
    end,
  },
})

T["completion"] = new_set()

T["completion"]["offers every subcommand"] = function()
  eq(vim.fn.getcompletion("Sivka ", "cmdline"), command.names())
end

T["completion"]["filters by prefix"] = function()
  eq(vim.fn.getcompletion("Sivka fa", "cmdline"), { "fake" })
  eq(vim.fn.getcompletion("Sivka zz", "cmdline"), {})
end

T["completion"]["offers a settled subcommand's own arguments"] = function()
  eq(vim.fn.getcompletion("Sivka fake ", "cmdline"), { "key=" })
end

T["completion"]["offers nothing for a subcommand that takes none"] = function()
  command.subcommands.fake.complete = nil
  eq(vim.fn.getcompletion("Sivka fake ", "cmdline"), {})
end

T["dispatch"] = new_set()

T["dispatch"]["rejects an unknown subcommand"] = function()
  MiniTest.expect.error(function()
    vim.cmd("Sivka bogus")
  end, "unknown subcommand")
end

T["dispatch"]["rejects a missing subcommand"] = function()
  MiniTest.expect.error(function()
    vim.cmd("Sivka")
  end, "expected a subcommand")
end

T["dispatch"]["forwards the remaining arguments and the bang"] = function()
  vim.cmd("Sivka! fake foo bar")
  eq(got, { args = { "foo", "bar" }, bang = true })
end

T["install"] = new_set()

local install = require("sivka.install")

---Runs `fn` with `install.run` replaced by `run_fn`, `vim.notify` recording
---into the `messages` it is given, and `installed` as the version already at
---`bin_path()` (nothing, by default).
---@param run_fn async fun(): boolean, string?
---@param fn fun(messages: { msg: string, level: integer }[])
---@param installed? string
local function with_install(run_fn, fn, installed)
  local original_run, original_notify = install.run, vim.notify
  local original_version_of = install.version_of
  local messages = {}
  install.run = run_fn
  ---@diagnostic disable-next-line: duplicate-set-field
  install.version_of = function()
    if installed then
      return installed, nil
    end
    return nil, "not installed"
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function(msg, level)
    table.insert(messages, { msg = msg, level = level })
  end
  local ok, err = pcall(fn, messages)
  install.run, vim.notify = original_run, original_notify
  install.version_of = original_version_of
  if not ok then
    error(err)
  end
end

local function succeeding()
  return true, nil
end

T["install"]["says it is building, then where it installed"] = function()
  with_install(succeeding, function(messages)
    eq({ require("sivka").install():wait(1000) }, { true, nil })
    eq(#messages, 2)
    eq(messages[1].msg:find("building sivka", 1, true) ~= nil, true)
    eq(messages[2].msg:find(install.bin_path(), 1, true) ~= nil, true)
  end)
end

T["install"]["reports the failure as an error"] = function()
  with_install(function()
    return false, "cargo is not on $PATH"
  end, function(messages)
    eq({ require("sivka").install():wait(1000) }, { false, "cargo is not on $PATH" })
    eq(messages[#messages], {
      msg = "sivka: install failed: cargo is not on $PATH",
      level = vim.log.levels.ERROR,
    })
  end)
end

T["install"]["does not start a second install while one runs"] = function()
  local runs = 0
  with_install(function()
    runs = runs + 1
    vim.async.sleep(50)
    return true, nil
  end, function(messages)
    local first = require("sivka").install()
    local second = require("sivka").install()
    first:wait(1000)

    eq(second, first)
    eq(runs, 1)
    eq(messages[2].level, vim.log.levels.WARN)
  end)
end

T["install"]["runs from the command line"] = function()
  with_install(succeeding, function(messages)
    vim.cmd("Sivka install")
    eq(
      vim.wait(1000, function()
        return #messages == 2
      end),
      true
    )
  end)
end

T["install"]["skips when the pinned version is already installed"] = function()
  local ran = false
  with_install(function()
    ran = true
    return true, nil
  end, function(messages)
    eq({ require("sivka").install():wait(1000) }, { true, nil })
    eq(ran, false)
    eq(messages[1].msg:find("already installed", 1, true) ~= nil, true)
  end, install.VERSION)
end

-- 0.3.0-dev is a local build, which semver ranks below 0.3.0.
T["install"]["builds over any other version"] = function()
  local ran = false
  with_install(function()
    ran = true
    return true, nil
  end, function()
    require("sivka").install():wait(1000)
    eq(ran, true)
  end, install.VERSION .. "-dev")
end

T["install"]["force builds over the pinned version"] = function()
  local ran = false
  with_install(function()
    ran = true
    return true, nil
  end, function()
    require("sivka").install({ force = true }):wait(1000)
    eq(ran, true)
  end, install.VERSION)
end

T["install"]["takes force from the bang"] = function()
  local ran = false
  with_install(function()
    ran = true
    return true, nil
  end, function(messages)
    vim.cmd("Sivka! install")
    vim.wait(1000, function()
      return #messages == 2
    end)
    eq(ran, true)
  end, install.VERSION)
end

T["install"]["does not build while daemon.path is set, even forced"] = function()
  config.setup({ daemon = { path = "/opt/sivka" } })
  local ran = false
  with_install(function()
    ran = true
    return true, nil
  end, function(messages)
    eq({ require("sivka").install({ force = true }):wait(1000) }, { true, nil })
    eq(ran, false)
    eq(messages[1].msg:find("nothing to install", 1, true) ~= nil, true)
  end, install.VERSION)
end

T["install"]["rejects an unsupported daemon.path"] = function()
  config.setup({ daemon = { path = "/opt/sivka" } })
  with_install(succeeding, function(messages)
    local ok, err = require("sivka").install():wait(1000)
    eq(ok, false)
    eq(tostring(err):find("is sivka 0.2.0", 1, true) ~= nil, true)
    eq(messages[1].level, vim.log.levels.ERROR)
    eq(messages[1].msg:find("unset daemon.path", 1, true) ~= nil, true)
  end, "0.2.0")
end

T["install"]["rejects a daemon.path whose version cannot be read"] = function()
  config.setup({ daemon = { path = "/opt/sivka" } })
  with_install(succeeding, function(messages)
    local ok, err = require("sivka").install():wait(1000)
    eq(ok, false)
    eq(tostring(err):find("cannot read its version", 1, true) ~= nil, true)
    eq(messages[1].level, vim.log.levels.ERROR)
  end)
end

T["install"]["rejects arguments"] = function()
  MiniTest.expect.error(function()
    vim.cmd("Sivka install now")
  end, "takes no arguments")
end

T["lua api"] = new_set()

T["lua api"]["has a function per subcommand"] = function()
  command.subcommands.fake = nil
  local sivka = require("sivka")
  for _, name in ipairs(command.names()) do
    eq({ name, type(sivka[name]) }, { name, "function" })
  end
end

T["lua api"]["exposes nothing the command line does not"] = function()
  local known = vim.list_extend({ "setup" }, command.names())
  for name in pairs(require("sivka")) do
    eq({ name, vim.tbl_contains(known, name) }, { name, true })
  end
end

return T
