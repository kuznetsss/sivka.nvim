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

T["setup()"]["keeps the daemon table when the user gives none"] = function()
  config.setup({})
  eq(config.current.daemon, {})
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

return T
