local MiniTest = require("mini.test")
local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local command = require("sivka.command")

-- A stand-in subcommand, so these cases cover the registry and not whichever
-- real subcommands happen to be in it.
local got

local T = new_set({
  hooks = {
    pre_case = function()
      got = nil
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
