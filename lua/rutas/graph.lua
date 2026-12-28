--- Grafo de routers. Cada nodo es un router (una variable, lo que devuelve una
--- función, un urls.py...) y cada arista dice bajo qué prefijo se monta uno en otro.
--- La ruta completa sale de subir desde el nodo hasta sus raíces.
local util = require("rutas.util")

---@class rutas.Route
---@field method string
---@field path string
---@field handler string
---@field file string
---@field line integer
---@field col integer
---@field framework string
---@field partial boolean  falta (o puede faltar) parte de la ruta
---@field ranked? boolean  choca a propósito con otra (rank de Rocket)
---@field roots? string[]  aplicaciones o routers principales de los que cuelga

local Graph = {}
Graph.__index = Graph

function Graph.new()
  return setmetatable({ routes = {}, parents = {}, own = {}, same = {} }, Graph)
end

function Graph:route(key, route)
  route.node = key
  self.routes[#self.routes + 1] = route
end

--- `a` y `b` son el mismo router con dos nombres.
function Graph:alias(a, b)
  a, b = self:find(a), self:find(b)
  if a ~= b then
    self.same[a] = b
  end
end

--- Nombre definitivo de un nodo tras aplicar los alias.
function Graph:find(key)
  while self.same[key] do
    key = self.same[key]
  end
  return key
end

---@param override? boolean  el prefijo sustituye al propio del hijo (Flask)
function Graph:edge(parent, child, prefix, override)
  if parent ~= child then
    self.parents[child] = self.parents[child] or {}
    table.insert(self.parents[child], { key = parent, prefix = prefix or "", override = override })
  end
end

---@param opts { framework: string, collapse?: boolean, is_partial?: fun(root: string): boolean }
---@return rutas.Route[]
function Graph:resolve(opts)
  local memo, visiting = {}, {}
  local all_parents, all_own = {}, {}
  for child, list in pairs(self.parents) do
    child = self:find(child)
    all_parents[child] = all_parents[child] or {}
    for _, parent in ipairs(list) do
      parent.key = self:find(parent.key)
      if parent.key ~= child then
        table.insert(all_parents[child], parent)
      end
    end
  end
  for key, prefix in pairs(self.own) do
    all_own[self:find(key)] = prefix
  end

  -- Prefijos posibles de un nodo: { [prefijo] = { partial, roots } }
  local function prefixes(key)
    if memo[key] then
      return memo[key]
    end
    if visiting[key] then
      return {}
    end
    visiting[key] = true
    local out = {}
    local own = all_own[key] or ""
    for _, parent in ipairs(all_parents[key] or {}) do
      for prefix, from in pairs(prefixes(parent.key)) do
        local full = util.join(prefix, parent.prefix, opts.collapse)
        full = parent.override and full or util.join(full, own, opts.collapse)
        local item = out[full] or { partial = true, roots = {} }
        item.partial = item.partial and from.partial
        for root in pairs(from.roots) do
          item.roots[root] = true
        end
        out[full] = item
      end
    end
    if next(out) == nil then
      out[own] = { partial = opts.is_partial ~= nil and opts.is_partial(key), roots = { [key] = true } }
    end
    visiting[key] = nil
    memo[key] = out
    return out
  end

  local out, seen = {}, {}
  for _, route in ipairs(self.routes) do
    local found = prefixes(self:find(route.node))
    local complete = vim.iter(vim.tbl_values(found)):any(function(item)
      return not item.partial
    end)
    for prefix, item in pairs(found) do
      local partial = item.partial
      -- Si se conoce una ruta completa, las parciales solo son ruido.
      if not (partial and complete) then
        local path = util.join(prefix, route.path, opts.collapse)
        path = path == "" and "/" or path
        local id = table.concat({ route.method, path, route.file, route.line, route.col }, "\0")
        if not seen[id] then
          seen[id] = true
          out[#out + 1] = {
            method = route.method,
            path = path,
            handler = route.handler,
            file = route.file,
            line = route.line,
            col = route.col,
            framework = route.framework or opts.framework,
            ranked = route.ranked,
            roots = vim.fn.sort(vim.tbl_keys(item.roots)),
            partial = partial or route.partial or path:find("‹", 1, true) ~= nil,
          }
        end
      end
    end
  end
  return out
end

return Graph
