if vim.g.loaded_sivka then
  return
end
vim.g.loaded_sivka = true

vim.api.nvim_create_user_command("Sivka", function(opts)
  require("sivka.command").run(opts)
end, {
  nargs = "*",
  bang = true,
  desc = "Interact with the tasksd daemon",
  complete = function(arg_lead, cmd_line, cursor_pos)
    return require("sivka.command").complete(arg_lead, cmd_line, cursor_pos)
  end,
})
