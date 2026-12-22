---Installs sivka for the ci workflow, through the entry point `:Sivka install`
---uses.

-- `require` resolves against the runtimepath; `nvim -l` starts with only the
-- Neovim runtime on it.
vim.opt.runtimepath:prepend(vim.fn.getcwd())

---Narration, not data: nothing reads this script's stdout, and selene's lua51
---standard library does not model `io.stderr`.
local function say(msg)
  io.write(msg .. "\n")
end

local TIMEOUT_MS = 20 * 60 * 1000

local task = require("sivka").install()
local finished, ok, err = task:pwait(TIMEOUT_MS)

if not finished then
  say(("install did not finish: %s"):format(tostring(ok)))
  task:close()
  os.exit(1)
end

if not ok then
  say(("install failed: %s"):format(tostring(err)))
  os.exit(1)
end
