--- Go: net/http (con método en el patrón, 1.22+), gin, echo, chi, fiber y gorilla/mux.
local Graph = require("rutas.graph")
local util = require("rutas.util")

local M = {
  name = "go",
  lang = "go",
  globs = { "*.go" },
  pattern = [[net/http"|gin-gonic/gin|labstack/echo|go-chi/chi|gofiber/fiber|gorilla/mux]],
}

local METHODS = {
  get = "GET",
  post = "POST",
  put = "PUT",
  delete = "DELETE",
  patch = "PATCH",
  head = "HEAD",
  options = "OPTIONS",
  any = "ANY",
  all = "ANY",
}

local text, field, children = util.text, util.field, util.children

local function is_router_type(kind)
  kind = kind:gsub("^%*", "")
  return kind:find("Router") ~= nil
    or vim.tbl_contains(
      { "gin.Engine", "gin.IRoutes", "echo.Echo", "echo.Group", "http.ServeMux", "chi.Mux", "fiber.App" },
      kind
    )
end

function M.scan(files, _, tick)
  local graph = Graph.new()
  local fns, by_name, bodies = {}, {}, {}

  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)
    if src then
      local dir = vim.fs.dirname(file)
      for _, node in ipairs(children(util.parse(src, "go"))) do
        local kind = node:type()
        if kind == "function_declaration" or kind == "method_declaration" then
          local name = text(field(node, "name"), src)
          local params = {}
          for _, param in ipairs(children(field(node, "parameters"))) do
            local type_node = field(param, "type")
            for _, id in ipairs(param:field("name")) do
              params[#params + 1] =
                { name = text(id, src), router = type_node ~= nil and is_router_type(text(type_node, src)) }
            end
          end
          local result = field(node, "result")
          local key = ("%s|%s@%d"):format(file, name, (node:start()))
          local fn = {
            key = key,
            name = name,
            dir = dir,
            params = params,
            method = kind == "method_declaration",
            router = result ~= nil and is_router_type(text(result, src)),
          }
          fns[key] = fn
          by_name[name] = by_name[name] or {}
          table.insert(by_name[name], fn)
          if field(node, "body") then
            bodies[#bodies + 1] = { fn = fn, node = field(node, "body"), src = src, file = file, dir = dir }
          end
        end
      end
    end
  end

  --- Función llamada como `f(...)`, `paquete.F(...)` o `valor.F(...)`.
  --- Si hay varias posibles no se elige ninguna.
  local function resolve(callee, src, dir)
    local name, package
    if callee:type() == "identifier" then
      name = text(callee, src)
    elseif callee:type() == "selector_expression" then
      name = text(field(callee, "field"), src)
      package = text(field(callee, "operand"), src)
    end
    local options = by_name[name] or {}
    if not package then
      options = vim.tbl_filter(function(fn)
        return fn.dir == dir and not fn.method
      end, options)
    else
      local exact = vim.tbl_filter(function(fn)
        return not fn.method and vim.fs.basename(fn.dir) == package
      end, options)
      if #exact > 0 then
        options = exact
      else
        options = vim.tbl_filter(function(fn)
          return fn.method
        end, options)
      end
    end
    return #options == 1 and options[1] or nil
  end

  for _, ctx in ipairs(bodies) do
    tick()
    local src, versions = ctx.src, 0
    local visit

    local function new_key()
      versions = versions + 1
      return ctx.fn.key .. "#" .. versions
    end

    local function literal(node)
      if not node then
        return nil
      end
      if node:type():find("string_literal$") then
        return (text(node, src):gsub('^["`]', ""):gsub('["`]$', ""))
      end
    end

    --- Router al que apunta una expresión: nodo del grafo y prefijo acumulado.
    local function router(node, env)
      local kind = node:type()
      if kind == "identifier" then
        local name = text(node, src)
        if env[name] then
          return env[name], ""
        elseif name == "http" then
          return ctx.dir .. "|http", ""
        end
      elseif kind == "selector_expression" then
        -- Campos como `s.router`: se comparten dentro del paquete.
        return ctx.dir .. "|." .. text(field(node, "field"), src), ""
      elseif kind == "call_expression" then
        local fn, args = field(node, "function"), children(field(node, "arguments"))
        if fn:type() == "selector_expression" then
          local name = text(field(fn, "field"), src)
          if name == "Group" or name == "PathPrefix" then
            local key, prefix = router(field(fn, "operand"), env)
            if key and args[1] then
              return key, util.join(prefix, literal(args[1]) or util.unknown(text(args[1], src)))
            end
          elseif name == "With" or name == "Subrouter" or name == "Use" then
            return router(field(fn, "operand"), env)
          end
        end
      end
    end

    --- Cuelga de `key` el router que da una expresión (variable, llamada, StripPrefix...).
    local function mount(key, node, prefix, env)
      local target, inner = router(node, env)
      if target and node:type() ~= "selector_expression" then
        graph:edge(key, target, util.join(prefix, inner))
      elseif node:type() == "call_expression" then
        local callee, args = field(node, "function"), children(field(node, "arguments"))
        if text(callee, src) == "http.StripPrefix" and args[2] then
          return mount(key, args[2], prefix, env)
        end
        local fn = resolve(callee, src, ctx.dir)
        if fn and fn.router then
          graph:edge(key, fn.key, prefix)
        end
      end
    end

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      graph:route(key, {
        method = method,
        path = path,
        handler = handler:type() == "func_literal" and "closure" or util.short(text(handler, src)),
        file = ctx.file,
        line = line,
        col = col,
      })
    end

    --- `r.Route("/x", func(r chi.Router) {...})` y `r.Group(func(r chi.Router) {...})`
    local function nested(key, prefix, literal_fn, env)
      local param = children(field(literal_fn, "parameters"))[1]
      local child = new_key()
      graph:edge(key, child, prefix)
      local inner = setmetatable({}, { __index = env })
      if param and field(param, "name") then
        inner[text(field(param, "name"), src)] = child
      end
      visit(field(literal_fn, "body"), inner)
    end

    --- Devuelve true si la llamada registra rutas y no hay que seguir dentro.
    local function route_call(node, env, methods)
      local fn, args = field(node, "function"), children(field(node, "arguments"))
      if fn:type() ~= "selector_expression" then
        return false
      end
      local name, operand = text(field(fn, "field"), src), field(fn, "operand")

      -- gorilla: r.HandleFunc("/x", h).Methods("GET", "POST")
      if name == "Methods" and operand:type() == "call_expression" then
        local list = {}
        for _, arg in ipairs(args) do
          list[#list + 1] = literal(arg) or text(arg, src):match("Method(%a+)$")
        end
        return route_call(operand, env, vim.tbl_map(string.upper, list))
      end

      local key, prefix = router(operand, env)
      if not key then
        return false
      end
      local last = args[#args]
      if (name == "Route" or name == "Group") and last and last:type() == "func_literal" then
        nested(key, util.join(prefix, literal(args[1]) or ""), last, env)
        return true
      end
      if #args < 2 then
        return false
      end

      local first = literal(args[1])
      if name == "Mount" and first then
        mount(key, args[2], util.join(prefix, first), env)
        return true
      elseif name == "Handle" or name == "HandleFunc" or name == "Method" or name == "MethodFunc" then
        if #args >= 3 then -- gin y chi: Handle("GET", "/x", h)
          local method = first or text(args[1], src):match("Method(%a+)$")
          local path = literal(args[2])
          if method and path then
            add(key, method:upper(), util.join(prefix, path), last, args[2])
            return true
          end
          return false
        end
        if not first then
          return false
        end
        local method, path = first:match("^(%u+)%s+(.*)$")
        path = path or first
        if path:find("/", 1, true) then
          path = path:gsub("^[^/]+", "") -- host opcional: "example.com/x"
          -- Montar otro mux: Handle("/api/", http.StripPrefix("/api", mux))
          local strip = args[2]:type() == "call_expression"
            and text(field(args[2], "function"), src) == "http.StripPrefix"
          if strip or (args[2]:type() == "identifier" and env[text(args[2], src)]) then
            mount(key, args[2], strip and util.join(prefix, path) or prefix, env)
            return true
          end
          for _, verb in ipairs(methods or { method or "ANY" }) do
            add(key, verb, util.join(prefix, path), last, args[1])
          end
          return true
        end
        return false
      end

      local method = METHODS[name:lower()]
      if method and first and (first == "" or first:sub(1, 1) == "/") then
        add(key, method, util.join(prefix, first), last, args[1])
        return true
      end
      return false
    end

    --- `v := expr`: una versión nueva de la variable, colgada de donde salga.
    local function bind(name, value, env)
      local key = new_key()
      local parent, prefix = router(value, env)
      if parent then
        graph:edge(parent, key, prefix)
      else
        mount(key, value, "", env)
      end
      env[name] = key
    end

    function visit(node, env)
      local kind = node:type()
      if kind == "short_var_declaration" or kind == "assignment_statement" then
        local left, right = children(field(node, "left")), children(field(node, "right"))
        for i, value in ipairs(right) do
          visit(value, env)
          if left[i] and left[i]:type() == "identifier" then
            local rhs = value:type()
            if rhs == "call_expression" or rhs == "identifier" or rhs == "selector_expression" then
              bind(text(left[i], src), value, env)
            end
          end
        end
        return
      elseif kind == "return_statement" then
        for _, list in ipairs(children(node)) do
          for _, value in ipairs(list:type() == "expression_list" and children(list) or { list }) do
            if ctx.fn.router then
              mount(ctx.fn.key, value, "", env)
            end
            visit(value, env)
          end
        end
        return
      elseif kind == "call_expression" then
        if route_call(node, env) then
          return
        end
        -- Pasar un router a otra función: users.Register(api)
        local args = children(field(node, "arguments"))
        local target
        for i, arg in ipairs(args) do
          local key, prefix = nil, nil
          if arg:type() ~= "selector_expression" then
            key, prefix = router(arg, env)
          end
          if key then
            target = target or resolve(field(node, "function"), src, ctx.dir)
            if target and target.params[i] and target.params[i].router then
              graph:edge(key, target.key .. ":" .. target.params[i].name, prefix)
            end
          end
        end
      end
      for _, child in ipairs(children(node)) do
        visit(child, env)
      end
    end

    local env = {}
    for _, param in ipairs(ctx.fn.params) do
      if param.router then
        env[param.name] = ctx.fn.key .. ":" .. param.name
      end
    end
    visit(ctx.node, env)
  end

  return graph:resolve({
    framework = M.name,
    -- Un router recibido o devuelto que no se sabe dónde se monta.
    is_partial = function(key)
      if fns[key] then
        return fns[key].router
      end
      local owner, param = key:match("^(.*@%d+):([%w_]+)$")
      return owner ~= nil and param ~= nil and fns[owner] ~= nil
    end,
  })
end

return M
