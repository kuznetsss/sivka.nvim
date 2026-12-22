local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local config = require("sivka.config")
local socket = require("sivka.socket")

local SCHEMES = { "global", "nvim_instance", "pwd", "project" }

---:cd, with the path escaped -- a temporary directory may hold anything.
---@param dir string
local function cd(dir)
  vim.cmd.cd(vim.fn.fnameescape(dir))
end

local original_cwd = vim.fn.getcwd(-1)
local temps = {}

local T = new_set({
  hooks = {
    pre_case = function()
      config.current = vim.deepcopy(config.default)
    end,
    post_case = function()
      cd(original_cwd)
    end,
    post_once = function()
      for _, path in ipairs(temps) do
        vim.fn.delete(path, "rf")
      end
    end,
  },
})

T["path()"] = new_set()

T["path()"]["defaults to one daemon per project"] = function()
  local default = socket.path()
  config.setup({ daemon = { socket = "project" } })
  eq(socket.path(), default)
end

T["path()"]["puts every built-in scheme under stdpath('state')"] = function()
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "sivka")
  for _, scheme in ipairs(SCHEMES) do
    config.setup({ daemon = { socket = scheme } })
    eq(vim.fs.dirname(socket.path()), dir)
  end
end

T["path()"]["gives the same answer on every call"] = function()
  for _, scheme in ipairs(SCHEMES) do
    config.setup({ daemon = { socket = scheme } })
    eq(socket.path(), socket.path())
  end
end

T["path()"]["names the nvim_instance socket after this process"] = function()
  config.setup({ daemon = { socket = "nvim_instance" } })
  eq(vim.fs.basename(socket.path()), ("nvim-%d.sock"):format(vim.uv.os_getpid()))
end

T["path()"]["follows the global working directory"] = function()
  config.setup({ daemon = { socket = "pwd" } })

  local original = vim.fn.getcwd(-1)
  local first = socket.path()

  cd(vim.fs.dirname(original))
  local second = socket.path()

  cd(original)
  eq(socket.path(), first)

  MiniTest.expect.no_equality(first, second)
end

T["path()"]["ignores a window-local directory"] = function()
  config.setup({ daemon = { socket = "pwd" } })

  local expected = socket.path()
  vim.cmd.vsplit()
  vim.cmd.lcd(vim.fn.fnameescape(vim.fs.dirname(vim.fn.getcwd(-1))))

  local ok, actual = pcall(socket.path)
  vim.cmd.close() -- leave the layout as the next case expects it

  eq(ok, true)
  eq(actual, expected)
end

---Under Neovim's temp directory, where no ancestor holds a project marker.
---@return string root, string deep
local function project_tree()
  local root = vim.fn.tempname()
  table.insert(temps, root)
  local deep = vim.fs.joinpath(root, "src", "nested")
  vim.fn.mkdir(deep, "p")
  return root, deep
end

T["path()"]["shares one socket across a project tree"] = function()
  config.setup({ daemon = { socket = "project" } })
  local root, deep = project_tree()
  vim.fn.mkdir(vim.fs.joinpath(root, ".git"), "p")

  cd(root)
  local at_root = socket.path()
  cd(deep)
  eq(socket.path(), at_root)
end

T["path()"]["falls back to the directory when nothing marks a root"] = function()
  config.setup({ daemon = { socket = "project" } })
  local root, deep = project_tree()

  cd(deep)
  local unmarked = socket.path()

  vim.fn.mkdir(vim.fs.joinpath(root, ".jj"), "p")
  local marked = socket.path()
  MiniTest.expect.no_equality(unmarked, marked)

  cd(root)
  eq(socket.path(), marked)
end

T["path()"]["takes a path from a function"] = function()
  config.setup({
    daemon = {
      socket = function()
        return "/tmp/sivka-custom.sock"
      end,
    },
  })
  eq(socket.path(), "/tmp/sivka-custom.sock")
end

---tostring() so a nil message fails the assertion instead of raising.
local function expect_contains(text, fragment)
  eq(tostring(text):find(fragment, 1, true) ~= nil, true)
end

T["path()"]["reports a function that returns no path"] = function()
  ---@diagnostic disable-next-line: missing-return
  config.setup({ daemon = { socket = function() end } })

  local path, err = socket.path()

  eq(path, nil)
  expect_contains(err, "daemon.socket returned nil, expected a path")
end

T["path()"]["reports a function that raises"] = function()
  config.setup({
    daemon = {
      socket = function()
        error("no session", 0)
      end,
    },
  })

  local path, err = socket.path()

  eq(path, nil)
  expect_contains(err, "daemon.socket failed: no session")
end

T["path()"]["rejects a path longer than sun_path"] = function()
  config.setup({
    daemon = {
      socket = function()
        return "/tmp/" .. string.rep("x", 120) .. ".sock"
      end,
    },
  })

  local path, err = socket.path()

  eq(path, nil)
  expect_contains(err, "the limit is 103")
end

return T
