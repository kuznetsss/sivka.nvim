local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local install = require("sivka.install")

local temps = {}

---An executable stand-in for sivka that prints `output` and exits `code`. A
---failing one writes to stderr, the stream `version_of` reports back.
---@param output string
---@param code? integer
---@return string path
local function fake_bin(output, code)
  local path = vim.fn.tempname()
  local redirect = (code or 0) ~= 0 and " >&2" or ""
  vim.fn.writefile({
    "#!/bin/sh",
    ("printf '%%s\\n' %s%s"):format(vim.fn.shellescape(output), redirect),
    ("exit %d"):format(code or 0),
  }, path)
  vim.fn.setfperm(path, "rwx------")
  table.insert(temps, path)
  return path
end

---A directory holding a fake `cargo` that writes its arguments to `<dir>/args`,
---then "builds" a sivka printing `sivka <version>` into its `--root`, or prints
---`stderr` and exits `code`.
---@param opts { version?: string, code?: integer, stderr?: string }
---@return string dir
local function fake_cargo_dir(opts)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  table.insert(temps, dir)
  local cargo = vim.fs.joinpath(dir, "cargo")
  vim.fn.writefile({
    "#!/bin/sh",
    ('echo "$@" > %s'):format(vim.fn.shellescape(vim.fs.joinpath(dir, "args"))),
    ("[ %d -ne 0 ] && { printf '%%s\\n' %s >&2; exit %d; }"):format(
      opts.code or 0,
      vim.fn.shellescape(opts.stderr or ""),
      opts.code or 0
    ),
    'while [ $# -gt 0 ]; do [ "$1" = --root ] && root=$2; shift; done',
    'mkdir -p "$root/bin"',
    ("printf '#!/bin/sh\\necho sivka %s\\n' > \"$root/bin/sivka\""):format(
      opts.version or install.VERSION
    ),
    'chmod +x "$root/bin/sivka"',
  }, cargo)
  vim.fn.setfperm(cargo, "rwx------")
  return dir
end

---Runs `install.run()` with `path_dir` as the whole of $PATH and `root()`
---pointing at a fresh temp directory.
---@param path_dir string
---@return boolean ok, string? err
local function run_with(path_dir)
  local root = vim.fn.tempname()
  table.insert(temps, root)
  local original_root, original_path = install.root, vim.env.PATH
  ---@diagnostic disable-next-line: duplicate-set-field
  install.root = function()
    return root
  end
  -- sh, mkdir, chmod and printf for the fake cargo.
  vim.env.PATH = path_dir .. ":/bin:/usr/bin"

  local ok, run_ok, err = pcall(function()
    return vim.async.run(install.run):wait(5000)
  end)
  install.root, vim.env.PATH = original_root, original_path
  if not ok then
    error(run_ok)
  end
  ---@cast run_ok boolean
  return run_ok, err
end

---tostring() so a nil message fails the assertion instead of raising.
local function expect_contains(text, fragment)
  eq(tostring(text):find(fragment, 1, true) ~= nil, true)
end

local T = new_set({
  hooks = {
    post_once = function()
      for _, path in ipairs(temps) do
        vim.fn.delete(path, "rf")
      end
    end,
  },
})

T["bin_path()"] = new_set()

-- Not inside the plugin's own directory: a plugin manager updating the plugin
-- would delete the binary with it.
T["bin_path()"]["lives under stdpath('data')"] = function()
  eq(vim.startswith(install.bin_path(), vim.fn.stdpath("data") .. "/"), true)
end

-- `cargo install --root <dir>` writes <dir>/bin/<name>.
T["bin_path()"]["is bin/sivka inside the root"] = function()
  eq(install.bin_path(), vim.fs.joinpath(install.root(), "bin", "sivka"))
end

T["is_supported()"] = new_set()

local pinned = assert(vim.version.parse(install.VERSION))

---@param major integer
---@param minor integer
---@param patch integer
local function semver(major, minor, patch)
  return ("%d.%d.%d"):format(major, minor, patch)
end

T["is_supported()"]["accepts the pinned version"] = function()
  eq(install.is_supported(install.VERSION), true)
end

T["is_supported()"]["accepts a later patch release"] = function()
  eq(install.is_supported(semver(pinned.major, pinned.minor, pinned.patch + 1)), true)
end

T["is_supported()"]["refuses the next minor release"] = function()
  eq(install.is_supported(semver(pinned.major, pinned.minor + 1, 0)), false)
end

T["is_supported()"]["refuses a pre-release of the pinned version"] = function()
  eq(install.is_supported(install.VERSION .. "-dev"), false)
end

T["is_supported()"]["refuses a string that is not a version"] = function()
  eq(install.is_supported("garbage"), false)
end

T["version_of()"] = new_set()

T["version_of()"]["reads the version"] = function()
  eq(install.version_of(fake_bin("sivka 0.3.0")), "0.3.0")
end

-- Semver needs the pre-release suffix to rank 0.3.0-dev below 0.3.0.
T["version_of()"]["keeps a pre-release suffix"] = function()
  eq(install.version_of(fake_bin("sivka 0.3.0-dev")), "0.3.0-dev")
end

T["version_of()"]["reports a binary that fails"] = function()
  local version, err = install.version_of(fake_bin("boom", 3))

  eq(version, nil)
  expect_contains(err, "boom")
end

T["version_of()"]["reports the exit code when stderr is empty"] = function()
  local version, err = install.version_of(fake_bin("", 3))

  eq(version, nil)
  expect_contains(err, "exit code 3")
end

T["version_of()"]["reports output that is not a sivka version"] = function()
  local version, err = install.version_of(fake_bin("tasksd 0.2.0"))

  eq(version, nil)
  expect_contains(err, "could not parse a version")
end

T["version_of()"]["reports a binary that cannot be spawned"] = function()
  local version, err = install.version_of("/nonexistent/sivka")

  eq(version, nil)
  eq(type(err), "string")
end

T["run()"] = new_set()

T["run()"]["succeeds when cargo builds the pinned version"] = function()
  local ok, err = run_with(fake_cargo_dir({}))

  eq(err, nil)
  eq(ok, true)
end

T["run()"]["asks cargo for exactly the pinned version, with locked dependencies"] = function()
  local dir = fake_cargo_dir({})
  run_with(dir)

  local args = vim.fn.readfile(vim.fs.joinpath(dir, "args"))[1]
  expect_contains(args, "install sivka ")
  expect_contains(args, "--version =" .. install.VERSION)
  expect_contains(args, "--locked")
end

T["run()"]["says how to get cargo when it is missing"] = function()
  local empty = vim.fn.tempname()
  vim.fn.mkdir(empty, "p")
  table.insert(temps, empty)

  local ok, err = run_with(empty)

  eq(ok, false)
  expect_contains(err, "cargo is not on $PATH")
end

T["run()"]["passes cargo's error through"] = function()
  local ok, err = run_with(fake_cargo_dir({ code = 101, stderr = "could not compile" }))

  eq(ok, false)
  expect_contains(err, "could not compile")
end

T["run()"]["rejects a build of the wrong version"] = function()
  local ok, err = run_with(fake_cargo_dir({ version = "0.2.0" }))

  eq(ok, false)
  expect_contains(err, "cargo built sivka 0.2.0, expected " .. install.VERSION)
end

return T
