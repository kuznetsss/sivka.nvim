local config = require("sivka.config")

local M = {}

-- sun_path is 104 bytes on macOS and 108 on Linux, NUL included. A longer path
-- binds to a silently truncated name instead of failing.
local MAX_PATH_BYTES = 104

-- Version control roots only: build files like Cargo.toml also sit in every
-- workspace member, so they would resolve to a crate, not the project.
local PROJECT_MARKERS = { ".git", ".jj", ".hg", ".svn" }

---@param path string
---@return string? path
---@return string? err
local function checked(path)
  if #path >= MAX_PATH_BYTES then
    return nil,
      ("socket path is %d bytes, the limit is %d: %s"):format(#path, MAX_PATH_BYTES - 1, path)
  end
  return path, nil
end

---@return string
local function socket_dir()
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "sivka")
  vim.fn.mkdir(dir, "p")
  return dir
end

---The global directory, not the window's: `client.get` drops the connection,
---with its subscriptions, whenever `path()` changes, so following :lcd would
---drop it on a window hop. fs_realpath keeps /tmp/x and /private/tmp/x on macOS
---from becoming two daemons.
---@return string
local function cwd()
  local dir = vim.fn.getcwd(-1)
  return vim.uv.fs_realpath(dir) or dir
end

---The directory is hashed to keep slashes out and the length down; the basename
---is only there to make `ls` readable.
---@param prefix string
---@param dir string
---@return string
local function name_for(prefix, dir)
  local label = vim.fs.basename(dir):gsub("[^%w._-]", "_"):sub(1, 20)
  return ("%s-%s-%s.sock"):format(prefix, label, vim.fn.sha256(dir):sub(1, 12))
end

---@alias sivka.SocketScheme "global"|"nvim_instance"|"pwd"|"project"

---@type table<sivka.SocketScheme, fun(): string>
local schemes = {
  global = function()
    return "global.sock"
  end,
  nvim_instance = function()
    return ("nvim-%d.sock"):format(vim.uv.os_getpid())
  end,
  pwd = function()
    return name_for("pwd", cwd())
  end,
  project = function()
    local dir = cwd()
    return name_for("project", vim.fs.root(dir, PROJECT_MARKERS) or dir)
  end,
}

---@param name any
---@return boolean
M.is_scheme = function(name)
  return type(name) == "string" and schemes[name] ~= nil
end

---The socket of the daemon this Neovim talks to, from `daemon.socket`.
---@return string? path
---@return string? err
M.path = function()
  local socket = config.current.daemon.socket

  if type(socket) == "function" then
    local ok, path = pcall(socket)
    if not ok then
      return nil, ("daemon.socket failed: %s"):format(tostring(path))
    end
    if type(path) ~= "string" or path == "" then
      return nil, ("daemon.socket returned %s, expected a path"):format(vim.inspect(path))
    end
    return checked(path)
  end

  return checked(vim.fs.joinpath(socket_dir(), schemes[socket]()))
end

return M
