local config = require("rutas.config")

local M = {}

M.METHODS = { "get", "post", "put", "patch", "delete", "head", "options", "trace", "ws", "any" }
M.FRAMEWORKS =
  { "axum", "actix", "rocket", "go", "spring", "fastapi", "flask", "django", "express", "hono", "nest", "blood" }

---@param opts? rutas.Config
function M.setup(opts)
  config.setup(opts)
end

--- Raíz del proyecto del buffer actual.
function M.root()
  local root = config.options.root
  if type(root) == "function" then
    root = root(0)
  end
  return root
    or vim.fs.root(0, ".git")
    or vim.fs.root(0, {
      "Cargo.toml",
      "go.mod",
      "pom.xml",
      "build.gradle",
      "build.gradle.kts",
      "manage.py",
      "pyproject.toml",
      "package.json",
    })
    or vim.fn.getcwd()
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "rutas.nvim" })
end

--- Separa los argumentos del comando en métodos y frameworks.
---@param args string[]
---@return table<string, boolean>? methods, table<string, boolean>|string frameworks_o_error
function M.parse_args(args)
  local methods, frameworks = {}, {}
  for _, arg in ipairs(args) do
    local word = arg:lower()
    if vim.tbl_contains(M.METHODS, word) then
      methods[word:upper()] = true
    elseif vim.tbl_contains(M.FRAMEWORKS, word) then
      frameworks[word] = true
    else
      return nil, arg
    end
  end
  return methods, frameworks
end

---@param routes rutas.Route[]
function M.filter(routes, methods, frameworks)
  return vim.tbl_filter(function(route)
    -- ANY también responde al método pedido.
    local method = next(methods) == nil or methods[route.method] or route.method == "ANY"
    return method and (next(frameworks) == nil or frameworks[route.framework])
  end, routes)
end

---@param args? string[]  por ejemplo { "post", "axum" }
function M.open(args)
  local methods, frameworks = M.parse_args(args or {})
  if not methods then
    return notify(
      ("No conozco `%s`. Usa un método (get, post…) o un framework (axum, go…)."):format(frameworks),
      vim.log.levels.ERROR
    )
  end
  local root = M.root()
  require("rutas.scan").async(root, function(routes, problems)
    if #problems > 0 then
      notify(table.concat(problems, "\n"), vim.log.levels.WARN)
    end
    local found = M.filter(routes, methods, frameworks)
    if #found == 0 then
      return notify("No encontré rutas en " .. vim.fn.fnamemodify(root, ":~"))
    end
    require("rutas.picker").open(found, ("Rutas (%d)"):format(#found), root)
  end)
end

return M
