local M = {}

M.VERSION = "0.3.0"

local VERSION_TIMEOUT_MS = 2000

---Whether a daemon reporting `version` speaks this client's protocol: a patch
---release of VERSION, but not the next minor, which is breaking under 0.x.
---@param version string
---@return boolean
M.is_supported = function(version)
  return vim.version.range("^" .. M.VERSION):has(version)
end

---The `--root` given to cargo.
---@return string
M.root = function()
  return vim.fs.joinpath(vim.fn.stdpath("data"), "sivka")
end

---@return string
M.bin_path = function()
  return vim.fs.joinpath(M.root(), "bin", "sivka")
end

---@param exe string path to sivka executable
---@return string? version nil when it could not be determined
---@return string? err
M.version_of = function(exe)
  -- vim.system raises rather than returns when the program cannot be spawned.
  local ok, result = pcall(function()
    return vim.system({ exe, "--version" }, { text = true }):wait(VERSION_TIMEOUT_MS)
  end)
  if not ok then
    return nil, tostring(result)
  end

  if result.code ~= 0 then
    local stderr = vim.trim(result.stderr or "")
    return nil, stderr ~= "" and stderr or ("exit code " .. result.code)
  end

  local stdout = vim.trim(result.stdout or "")
  local version = stdout:match("^sivka (%S+)")
  if not version then
    return nil, ("could not parse a version from %q"):format(stdout)
  end
  return version, nil
end

---`--root` keeps the binary out of ~/.cargo/bin, where it could shadow a sivka
---the user manages themselves.
---@return string[]
local function cargo_argv()
  return {
    "cargo",
    "install",
    "sivka",
    "--version",
    "=" .. M.VERSION,
    "--locked",
    "--force",
    "--root",
    M.root(),
  }
end

---Builds sivka with cargo into `root()`, then checks the result. Closing the
---task running it stops cargo.
---@async
---@return boolean ok
---@return string? err
M.run = function()
  if vim.fn.executable("cargo") == 0 then
    return false, "cargo is not on $PATH; install a Rust toolchain: https://rustup.rs"
  end

  -- pawait, because vim.system raises rather than returns when it cannot spawn.
  local spawned, result = vim.async.pawait(3, vim.system, cargo_argv(), { text = true })
  -- vim.system's callback resumes this task in a fast-event context, where
  -- version_of (and the caller's vim.notify) are not allowed.
  vim.async.await(vim.schedule)

  if not spawned then
    return false, tostring(result)
  end
  local completed = result --[[@as vim.SystemCompleted]]
  if completed.code ~= 0 then
    local stderr = vim.trim(completed.stderr or "")
    return false, stderr ~= "" and stderr or ("cargo exited with code " .. completed.code)
  end

  local version, err = M.version_of(M.bin_path())
  if not version then
    return false, ("cargo finished, but %s: %s"):format(M.bin_path(), err)
  end
  if version ~= M.VERSION then
    return false, ("cargo built sivka %s, expected %s"):format(version, M.VERSION)
  end
  return true, nil
end

return M
