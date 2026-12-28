local config = require("rutas.config")

local M = {}

M.METHODS = { "get", "post", "put", "patch", "delete", "head", "options", "trace", "ws", "any" }
M.FRAMEWORKS = {
  "axum",
  "actix",
  "rocket",
  "go",
  "spring",
  "fastapi",
  "flask",
  "django",
  "express",
  "hono",
  "fastify",
  "nest",
  "blood",
}

---@param opts? rutas.Config
function M.setup(opts)
  config.setup(opts)
end

local MANIFESTS = {
  "Cargo.toml",
  "go.mod",
  "pom.xml",
  "build.gradle",
  "build.gradle.kts",
  "manage.py",
  "pyproject.toml",
  "package.json",
}

--- Raíz del proyecto del buffer actual.
function M.root()
  local root = config.options.root
  if type(root) == "function" then
    root = root(0)
  end
  return root or vim.fs.root(0, ".git") or vim.fs.root(0, MANIFESTS) or vim.fn.getcwd()
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "rutas.nvim" })
end

--- Separa los argumentos del comando en métodos, frameworks y una URL.
---@param args string[]
---@return table<string, boolean>? methods, table<string, boolean>|string frameworks_o_error, string? url
function M.parse_args(args)
  local methods, frameworks, url = {}, {}, nil
  for _, arg in ipairs(args) do
    local word = arg:lower()
    if vim.tbl_contains(M.METHODS, word) then
      methods[word:upper()] = true
    elseif vim.tbl_contains(M.FRAMEWORKS, word) then
      frameworks[word] = true
    elseif arg:find("/", 1, true) then
      url = arg
    else
      return nil, arg
    end
  end
  return methods, frameworks, url
end

---@param routes rutas.Route[]
function M.filter(routes, methods, frameworks)
  return vim.tbl_filter(function(route)
    -- ANY también responde al método pedido.
    local method = next(methods) == nil or methods[route.method] or route.method == "ANY"
    return method and (next(frameworks) == nil or frameworks[route.framework])
  end, routes)
end

--- Rutas con el mismo método y la misma forma dentro de la misma aplicación.
---@param routes rutas.Route[]
function M.repeated(routes)
  local shape = require("rutas.url").shape
  local groups, dirs = {}, {}
  --- Sin router conocido, la aplicación es la carpeta con el manifiesto.
  local function project(file)
    local dir = vim.fs.dirname(file)
    dirs[dir] = dirs[dir] or vim.fs.root(file, MANIFESTS) or ""
    return dirs[dir]
  end
  for i, route in ipairs(routes) do
    if not route.partial and not route.ranked then
      for _, root in ipairs(route.roots or { project(route.file) }) do
        local id = table.concat({ route.framework, root, route.method, shape(route.path) }, "\0")
        groups[id] = groups[id] or {}
        table.insert(groups[id], i)
      end
    end
  end
  local found = {}
  for _, group in pairs(groups) do
    for _, i in ipairs(#group > 1 and group or {}) do
      found[i] = true
    end
  end
  local out = {}
  for i, route in ipairs(routes) do
    if found[i] then
      out[#out + 1] = route
    end
  end
  return out
end

--- Analiza el proyecto y pasa las rutas que cumplen los filtros.
local function collect(methods, frameworks, cb)
  local root = M.root()
  require("rutas.scan").async(root, function(routes, problems)
    if #problems > 0 then
      notify(table.concat(problems, "\n"), vim.log.levels.WARN)
    end
    cb(M.filter(routes, methods, frameworks), root)
  end)
end

local function show(routes, title, root)
  require("rutas.picker").open(routes, ("%s (%d)"):format(title, #routes), root)
end

--- Va a la ruta que atiende una URL; si hay varias, deja elegir.
local function go(url, methods, frameworks, hint)
  collect(methods, frameworks, function(routes, root)
    local match = require("rutas.url").match
    local found = {}
    if hint then
      found = match(M.filter(routes, { [hint] = true }, {}), url)
    end
    if #found == 0 then
      found = match(routes, url)
    end
    local label = url:gsub("\1", "…")
    if #found == 0 then
      notify("Ninguna ruta atiende " .. label)
    elseif #found == 1 then
      require("rutas.picker").jump(found[1])
    else
      show(found, label, root)
    end
  end)
end

--- Va al handler de la URL que hay bajo el cursor: `fetch("/api/x")`, `hx-get="/x"`…
function M.cursor()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local url, method = require("rutas.url").under(vim.api.nvim_get_current_line(), col)
  if not url then
    return notify("No hay ninguna URL en esta línea")
  end
  go(url, {}, {}, method)
end

---@param args? string[]  por ejemplo { "post", "axum" }, { "/users/42" } o { "repetidas" }
function M.open(args)
  args = vim.list_slice(args or {})
  if args[1] == "cursor" then
    return M.cursor()
  end
  local repeated = args[1] == "repetidas"
  if repeated then
    table.remove(args, 1)
  end
  local methods, frameworks, url = M.parse_args(args)
  if not methods then
    return notify(
      ("No conozco `%s`. Usa un método (get, post…), un framework (axum, go…) o una URL (/users/42)."):format(
        frameworks
      ),
      vim.log.levels.ERROR
    )
  elseif url then
    return go(url, methods, frameworks)
  end
  collect(methods, frameworks, function(routes, root)
    if repeated then
      routes = M.repeated(routes)
      if #routes == 0 then
        return notify("No hay rutas repetidas")
      end
      return show(routes, "Rutas repetidas", root)
    elseif #routes == 0 then
      return notify("No encontré rutas en " .. vim.fn.fnamemodify(root, ":~"))
    end
    show(routes, "Rutas", root)
  end)
end

return M
