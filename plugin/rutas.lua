if vim.g.loaded_rutas then
  return
end
vim.g.loaded_rutas = true

vim.api.nvim_create_user_command("Rutas", function(cmd)
  require("rutas").open(cmd.fargs)
end, {
  nargs = "*",
  desc = "Buscar rutas HTTP del proyecto",
  complete = function(lead)
    local rutas = require("rutas")
    return vim.tbl_filter(function(word)
      return vim.startswith(word, lead:lower())
    end, vim.list_extend(vim.list_extend({ "cursor", "repetidas" }, rutas.METHODS), rutas.FRAMEWORKS))
  end,
})
