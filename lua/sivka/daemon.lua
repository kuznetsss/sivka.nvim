local config = require("sivka.config")
local install = require("sivka.install")

local M = {}

local PROBE_INTERVAL_MS = 50
local PROBE_ATTEMPTS = 40

---@alias sivka.ExeSource "config"|"installed"

---The sivka binary to launch: `daemon.path` when set, else ours. A `daemon.path`
---that does not run is still returned, so the failure names it rather than
---quietly launching a different binary.
---@return string exe
---@return sivka.ExeSource source
M.executable = function()
  local path = config.current.daemon.path
  if path then
    -- vim.system hands argv[0] to the OS untouched, so `~` and `$VAR` must be
    -- expanded here.
    return vim.fs.normalize(path), "config"
  end
  return install.bin_path(), "installed"
end

---Config keys passed only when set, so sivka's own defaults apply otherwise.
local TUNING_FLAGS = {
  { "thread_number", "--thread-number" },
  { "task_buffer_size", "--process-buffer-size" },
  { "graceful_period", "--graceful-period" },
  { "shutdown_period", "--shutdown-period" },
  { "finished_tasks_capacity", "--finished-tasks-capacity" },
}

---@param socket_path string
---@return string[]
M.argv = function(socket_path)
  local daemon = config.current.daemon
  -- A detached daemon has no terminal, so console logging would go nowhere.
  local argv = { M.executable(), "--quiet" }
  if daemon.log_file then
    vim.list_extend(argv, { "--log-file", vim.fs.normalize(daemon.log_file) })
  end
  for _, flag in ipairs(TUNING_FLAGS) do
    local value = daemon[flag[1]]
    if value ~= nil then
      vim.list_extend(argv, { flag[2], tostring(value) })
    end
  end
  return vim.list_extend(argv, { "--", socket_path })
end

---@return string? err with advice that depends on who supplied the binary.
local function check_version()
  local exe, source = M.executable()
  local version, err = install.version_of(exe)
  if version and install.is_supported(version) then
    return nil
  end

  local problem = version
      and ("is sivka %s, this client needs ^%s"):format(version, install.VERSION)
    or ("cannot report its version: %s"):format(err)
  if source == "config" then
    return ("daemon.path %s %s; update it, or unset daemon.path and run `:Sivka install`"):format(
      exe,
      problem
    )
  end
  return ("%s %s; run `:Sivka install`"):format(exe, problem)
end

---A raw libuv connect rather than a client, because vim.lsp.rpc.connect cannot
---report a refused connection: it warns and returns a client that buffers writes.
---@async
---@param socket_path string
---@return boolean
local function probe(socket_path)
  local pipe = assert(vim.uv.new_pipe(false))
  local err = vim.async.await(3, pipe.connect, pipe, socket_path)
  pipe:close()
  vim.async.await(vim.schedule)
  return err == nil
end

---sivka binds without unlinking first, so the file left by a daemon that was
---killed rather than shut down makes the next bind fail.
---@param socket_path string
local function remove_stale_socket(socket_path)
  local stat = vim.uv.fs_stat(socket_path)
  if stat and stat.type == "socket" then
    vim.uv.fs_unlink(socket_path)
  end
end

---Makes sure a daemon is listening on `socket_path`, launching one if not.
---@async
---@param socket_path string
---@return boolean ok
---@return string? err
M.ensure = function(socket_path)
  if probe(socket_path) then
    return true, nil
  end

  local version_err = check_version()
  if version_err then
    return false, version_err
  end

  remove_stale_socket(socket_path)

  ---@type vim.SystemCompleted?
  local exited
  -- stderr is captured so a daemon that dies at startup reports its own error.
  -- The detached daemon keeps that pipe after Neovim exits; `--quiet` keeps it
  -- from writing there.
  local spawned, proc = pcall(
    vim.system,
    M.argv(socket_path),
    { detach = config.current.daemon.detached, stdout = false, text = true },
    function(out)
      exited = out
    end
  )
  if not spawned then
    return false, ("could not launch sivka: %s"):format(tostring(proc))
  end
  ---@cast proc vim.SystemObj

  for _ = 1, PROBE_ATTEMPTS do
    vim.async.sleep(PROBE_INTERVAL_MS)
    if exited then
      local stderr = vim.trim(exited.stderr or "")
      return false,
        ("sivka exited with code %d at startup%s"):format(
          exited.code,
          stderr ~= "" and (": " .. stderr) or ""
        )
    end
    if probe(socket_path) then
      return true, nil
    end
  end

  proc:kill("sigterm")
  return false,
    ("sivka did not listen on %s within %d ms"):format(
      socket_path,
      PROBE_INTERVAL_MS * PROBE_ATTEMPTS
    )
end

return M
