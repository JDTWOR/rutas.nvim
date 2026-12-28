local M = {}

---@class rutas.Config
M.defaults = {
  ---@type "auto"|"snacks"|"select"
  picker = "auto",
  --- Raíz del proyecto. Una función recibe el buffer actual.
  ---@type nil|string|fun(buf: integer): string
  root = nil,
  --- Servidor que se pone en los `curl` copiados.
  base_url = "http://localhost:3000",
  --- Pon un framework a `false` para no buscarlo.
  frameworks = {
    axum = true,
    actix = true,
    rocket = true,
    go = true,
    spring = true,
    python = true,
    django = true,
    express = true,
    nest = true,
    blood = true,
  },
  --- Globs de ripgrep que se ignoran, además de lo que diga .gitignore.
  exclude = {
    "**/node_modules/**",
    "**/target/**",
    "**/vendor/**",
    "**/dist/**",
    "**/build/**",
    "**/.venv/**",
    "**/venv/**",
    "**/site-packages/**",
    "**/tests/**",
    "**/__tests__/**",
    "*.test.*",
    "*.spec.*",
    "*.d.ts",
    "**/src/test/**",
    "*_test.go",
    "test_*.py",
    "*_test.py",
  },
}

---@type rutas.Config
M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

return M
