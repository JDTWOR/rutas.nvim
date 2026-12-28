local M = {}

function M.check()
  local health = vim.health
  health.start("rutas.nvim")

  if vim.fn.has("nvim-0.12") == 1 then
    health.ok("Neovim 0.12 o superior")
  else
    health.error("Hace falta Neovim 0.12 o superior")
  end

  if vim.fn.executable("rg") == 1 then
    health.ok("ripgrep encontrado")
  else
    health.error("Falta ripgrep (rg)")
  end

  if _G.Snacks and Snacks.picker then
    health.ok("snacks.nvim encontrado")
  else
    health.info("Sin snacks.nvim: se usará vim.ui.select")
  end

  for lang, use in pairs({
    rust = "Axum, Actix y Rocket",
    go = "Go",
    java = "Spring",
    python = "FastAPI, Flask y Django",
    javascript = "Express, Hono, Fastify y NestJS",
    typescript = "Express, Hono, Fastify y NestJS",
    tsx = "Express, Hono, Fastify y NestJS",
  }) do
    if pcall(vim.treesitter.language.inspect, lang) then
      health.ok(("Parser `%s` (%s)"):format(lang, use))
    else
      health.warn(("Falta el parser `%s`: no se verán rutas de %s"):format(lang, use), ":TSInstall " .. lang)
    end
  end
end

return M
