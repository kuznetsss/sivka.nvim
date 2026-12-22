local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local config = require("sivka.config")

-- `require` caches the module, so `config.current` outlives each case.
local T = new_set({
  hooks = {
    pre_case = function()
      config.current = vim.deepcopy(config.default)
    end,
  },
})

T["setup()"] = new_set()

T["setup()"]["accepts no arguments"] = function()
  config.setup()
  eq(config.current, config.default)
end

T["setup()"]["keeps the daemon defaults when the user gives none"] = function()
  config.setup({})
  eq(config.current.daemon, { socket = "project", detached = true })
end

T["setup()"]["takes daemon.path"] = function()
  config.setup({ daemon = { path = "~/bin/sivka" } })
  eq(config.current.daemon.path, "~/bin/sivka")
end

T["setup()"]["does not mutate the defaults"] = function()
  config.setup({ daemon = { path = "~/bin/sivka" } })
  eq(config.default.daemon.path, nil)
end

T["setup()"]["rejects a daemon.path that is not a string"] = function()
  MiniTest.expect.error(function()
    ---@diagnostic disable-next-line: assign-type-mismatch
    config.setup({ daemon = { path = 42 } })
  end, "opts.daemon.path")
end

T["setup()"]["rejects a detached that is not a boolean"] = function()
  MiniTest.expect.error(function()
    ---@diagnostic disable-next-line: assign-type-mismatch
    config.setup({ daemon = { detached = "yes" } })
  end, "opts.daemon.detached")
end

T["setup()"]["rejects a log_file that is not a string"] = function()
  MiniTest.expect.error(function()
    ---@diagnostic disable-next-line: assign-type-mismatch
    config.setup({ daemon = { log_file = true } })
  end, "opts.daemon.log_file")
end

T["setup()"]["rejects a thread_number of 0"] = function()
  MiniTest.expect.error(function()
    config.setup({ daemon = { thread_number = 0 } })
  end, "opts.daemon.thread_number")
end

T["setup()"]["rejects a shutdown_period of 0"] = function()
  MiniTest.expect.error(function()
    config.setup({ daemon = { shutdown_period = 0 } })
  end, "opts.daemon.shutdown_period")
end

T["setup()"]["takes 0 for the other numbers"] = function()
  config.setup({
    daemon = {
      task_buffer_size = 0,
      graceful_period = 0,
      finished_tasks_capacity = 0,
    },
  })
  eq(config.current.daemon.graceful_period, 0)
end

T["setup()"]["rejects a fractional number"] = function()
  MiniTest.expect.error(function()
    config.setup({ daemon = { graceful_period = 1.5 } })
  end, "opts.daemon.graceful_period")
end

T["setup()"]["rejects a number given as a string"] = function()
  MiniTest.expect.error(function()
    ---@diagnostic disable-next-line: assign-type-mismatch
    config.setup({ daemon = { task_buffer_size = "10000" } })
  end, "opts.daemon.task_buffer_size")
end

T["setup()"]["takes a socket scheme or function"] = function()
  local fn = function()
    return "/tmp/x.sock"
  end
  config.setup({ daemon = { socket = "global" } })
  eq(config.current.daemon.socket, "global")
  config.setup({ daemon = { socket = fn } })
  eq(config.current.daemon.socket, fn)
end

T["setup()"]["rejects an unknown socket scheme"] = function()
  MiniTest.expect.error(function()
    ---@diagnostic disable-next-line: assign-type-mismatch
    config.setup({ daemon = { socket = "session" } })
  end, "opts.daemon.socket")
end

return T
