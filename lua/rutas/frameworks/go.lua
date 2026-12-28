--- Go: net/http (con método en el patrón, 1.22+), gin, echo, chi, fiber y gorilla/mux.
---
--- Para saber a qué función va `h.Register(api)` se deducen tipos sencillos:
--- constructores, `&Tipo{}`, parámetros, receptores y campos de structs.
local Graph = require("rutas.graph")
local util = require("rutas.util")

local M = {
  name = "go",
  lang = "go",
  globs = { "*.go" },
  marker = [["(net/http|github\.com/(gin-gonic/gin|labstack/echo|go-chi/chi|gofiber/fiber|gorilla/mux)[^"]*)"]],
  -- Los handlers y constructores pueden vivir en archivos que no importan el framework.
  pattern = [[^package ]],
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

--- Tipo de cualquier router, venga del framework que venga.
local ROUTER = "router"

local ROUTER_TYPES = {
  ["gin.Engine"] = true,
  ["gin.IRoutes"] = true,
  ["echo.Echo"] = true,
  ["echo.Group"] = true,
  ["http.ServeMux"] = true,
  ["chi.Mux"] = true,
  ["fiber.App"] = true,
  ["fiber.Group"] = true,
}

local CONSTRUCTORS = {
  ["gin.Default"] = true,
  ["gin.New"] = true,
  ["echo.New"] = true,
  ["fiber.New"] = true,
  ["chi.NewRouter"] = true,
  ["chi.NewMux"] = true,
  ["mux.NewRouter"] = true,
  ["http.NewServeMux"] = true,
}

-- Encadenado de gorilla/mux: r.Path("/x").Methods("GET").HandlerFunc(h)
local BUILDER = {
  Methods = true,
  Name = true,
  Queries = true,
  Headers = true,
  Schemes = true,
  Host = true,
  Path = true,
  PathPrefix = true,
  Handler = true,
  HandlerFunc = true,
}

local text, field, children = util.text, util.field, util.children

local function known_router(name)
  local package, kind = name:match("^([%w_]+)%.([%w_]+)$")
  if ROUTER_TYPES[name] then
    return true
  end
  return kind ~= nil
    and kind:find("Router") ~= nil
    and vim.tbl_contains({ "gin", "chi", "fiber", "mux", "echo" }, package)
end

function M.scan(files, root, tick)
  local graph = Graph.new()
  local fns, functions, methods, by_method = {}, {}, {}, {}
  local structs, consts, bodies = {}, {}, {}
  local modules, dirs, sources = {}, {}, {}

  -- ─── Paquetes: de la ruta de un import a su carpeta ─────
  local checked = {}
  for _, file in ipairs(files) do
    local dir = vim.fs.dirname(file)
    dirs[dir] = true
    while not checked[dir] and #dir >= #root do
      checked[dir] = true
      local name = vim.uv.fs_stat(dir .. "/go.mod") and (util.read(dir .. "/go.mod") or ""):match("module%s+(%S+)")
      if name then
        modules[#modules + 1] = { name = (name:gsub('"', "")), dir = dir }
      end
      dir = vim.fs.dirname(dir)
    end
  end

  local function package_dir(path, from)
    local best
    for _, mod in ipairs(modules) do
      if path == mod.name or vim.startswith(path, mod.name .. "/") then
        local dir = mod.dir .. path:sub(#mod.name + 1)
        -- Con módulos del mismo nombre gana el que contiene a quien importa.
        if dirs[dir] and (not best or vim.startswith(from, mod.dir .. "/")) then
          best = dir
        end
      end
    end
    return best
  end

  -- ─── Primera pasada: funciones, structs y constantes ────
  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)
    if src then
      local dir = vim.fs.dirname(file)
      local tree = util.parse(src, "go")
      local imports = {}
      sources[#sources + 1] = { file = file, dir = dir, src = src, tree = tree, imports = imports }
      functions[dir] = functions[dir] or {}
      consts[dir] = consts[dir] or {}

      local function import(node)
        for _, child in ipairs(children(node)) do
          if child:type() == "import_spec" then
            local path = text(field(child, "path"), src):sub(2, -2)
            local base = path:gsub("/v%d+$", ""):match("[^/]+$"):gsub("%.v%d+$", "")
            local alias = field(child, "name") and text(field(child, "name"), src) or base
            imports[alias] = { base = base, dir = package_dir(path, file) }
          else
            import(child)
          end
        end
      end
      for _, node in ipairs(children(tree)) do
        if node:type() == "import_declaration" then
          import(node)
        end
      end
    end
  end

  --- Tipo de una anotación: ROUTER, "carpeta|Tipo" si es del proyecto, o "pkg.Tipo".
  local function type_of(node, unit)
    if not node then
      return nil
    end
    local kind = node:type()
    if kind == "pointer_type" or kind == "parenthesized_type" then
      return type_of(children(node)[1], unit)
    elseif kind == "generic_type" then
      return type_of(field(node, "type"), unit)
    elseif kind == "type_identifier" then
      return unit.dir .. "|" .. text(node, unit.src)
    elseif kind == "qualified_type" then
      local import = unit.imports[text(field(node, "package"), unit.src)]
      local name = text(field(node, "name"), unit.src)
      -- Primero los conocidos: el framework puede estar dentro del proyecto.
      local full = (import and import.base or text(field(node, "package"), unit.src)) .. "." .. name
      if known_router(full) then
        return ROUTER
      end
      return import and import.dir and import.dir .. "|" .. name or full
    end
    return text(node, unit.src)
  end

  local function result_type(node, unit)
    if node and node:type() == "parameter_list" then
      node = children(node)[1]
      return node and type_of(field(node, "type"), unit)
    end
    return type_of(node, unit)
  end

  for _, unit in ipairs(sources) do
    tick()
    local src = unit.src
    for _, node in ipairs(children(unit.tree)) do
      local kind = node:type()
      if kind == "type_declaration" then
        for _, spec in ipairs(children(node)) do
          local body = field(spec, "type")
          if body and body:type() == "struct_type" then
            local fields = {}
            for _, item in ipairs(children(children(body)[1])) do
              local item_type = type_of(field(item, "type"), unit)
              local names = item:field("name")
              for _, name in ipairs(names) do
                fields[text(name, src)] = item_type
              end
              if #names == 0 and item_type then -- campo embebido
                fields[item_type:match("[%w_]+$") or ""] = item_type
                fields[1] = fields[1] or item_type
              end
            end
            structs[unit.dir .. "|" .. text(field(spec, "name"), src)] = fields
          end
        end
      elseif kind == "const_declaration" or kind == "var_declaration" then
        local function specs(parent)
          for _, spec in ipairs(children(parent)) do
            if spec:type() == "const_spec" or spec:type() == "var_spec" then
              local values = children(field(spec, "value"))
              for i, name in ipairs(spec:field("name")) do
                if values[i] then
                  consts[unit.dir][text(name, src)] = { node = values[i], unit = unit }
                end
              end
            elseif spec:type() == "var_spec_list" then
              specs(spec)
            end
          end
        end
        specs(node)
      elseif kind == "function_declaration" or kind == "method_declaration" then
        local name = text(field(node, "name"), src)
        local params = {}
        for _, param in ipairs(children(field(node, "parameters"))) do
          local param_type = type_of(field(param, "type"), unit)
          for _, id in ipairs(param:field("name")) do
            params[#params + 1] = { name = text(id, src), type = param_type }
          end
        end
        local body = field(node, "body")
        local result = result_type(field(node, "result"), unit)
        local builds = body ~= nil
          and result ~= nil
          and (result == ROUTER or result == "http.Handler" or result == "http.HandlerFunc")
        if builds and result ~= ROUTER then
          -- Devuelve http.Handler: solo es un router si lo crea o lo guarda.
          local code = text(body, src)
          builds = code:find("NewRouter%(")
            or code:find("NewServeMux%(")
            or code:find("gin%.%u")
            or code:find("echo%.New%(")
            or code:find("[rR]outer")
            or code:find("[mM]ux")
        end
        local fn = {
          key = ("%s|%s@%d"):format(unit.file, name, (node:start())),
          name = name,
          params = params,
          result = result,
          builds = builds and true or false,
        }
        fns[fn.key] = fn
        local receiver = field(node, "receiver")
        if receiver then
          local param = children(receiver)[1]
          local owner = param and type_of(field(param, "type"), unit)
          if owner then
            fn.receiver = { name = field(param, "name") and text(field(param, "name"), src), type = owner }
            methods[owner] = methods[owner] or {}
            methods[owner][name] = fn
          end
          by_method[name] = by_method[name] or {}
          table.insert(by_method[name], fn)
        else
          functions[unit.dir][name] = fn
        end
        if body then
          bodies[#bodies + 1] = { fn = fn, node = body, src = src, unit = unit }
        end
      end
    end
  end

  -- ─── Segunda pasada ─────────────────────────────────────
  for _, ctx in ipairs(bodies) do
    tick()
    local src, unit, versions = ctx.src, ctx.unit, 0
    local strings, types = {}, {}
    local visit, infer, router

    local function new_key()
      versions = versions + 1
      return ctx.fn.key .. "#" .. versions
    end

    --- Valor de un texto: literal, constante o concatenación.
    local function literal(node, where, depth)
      where, depth = where or unit, depth or 0
      if not node or depth > 5 then
        return nil
      end
      local kind = node:type()
      if kind:find("string_literal$") then
        return (text(node, where.src):sub(2, -2))
      elseif kind == "identifier" then
        local name = text(node, where.src)
        local const = consts[where.dir][name]
        return strings[name] or (const and literal(const.node, const.unit, depth + 1))
      elseif kind == "selector_expression" then
        local import = where.imports[text(field(node, "operand"), where.src)]
        local const = import and import.dir and consts[import.dir][text(field(node, "field"), where.src)]
        return const and literal(const.node, const.unit, depth + 1)
      elseif kind == "binary_expression" and text(node, where.src):find("+", 1, true) then
        local left = literal(field(node, "left"), where, depth + 1)
        local right = literal(field(node, "right"), where, depth + 1)
        return (left or right)
          and (left or util.unknown(text(field(node, "left"), where.src)))
            .. (right or util.unknown(text(field(node, "right"), where.src)))
      end
    end

    --- "GET", http.MethodGet o echo.GET
    local function verb(node)
      local value = literal(node)
      if not value then
        local name = text(node, src):match("%.([%w]+)$") or ""
        value = name:gsub("^Method", "")
      end
      value = value:upper()
      return METHODS[value:lower()] or value
    end

    --- Función a la que se llama o que se pasa como valor.
    local function resolve(node, env)
      if node:type() == "identifier" then
        return functions[unit.dir][text(node, src)]
      elseif node:type() ~= "selector_expression" then
        return nil
      end
      local operand, name = field(node, "operand"), text(field(node, "field"), src)
      local import = operand:type() == "identifier" and unit.imports[text(operand, src)]
      if import and not types[text(operand, src)] then
        return import.dir and functions[import.dir][name] or nil
      end
      local owner, seen = infer(operand, env), 0
      while owner and seen < 5 do
        if methods[owner] and methods[owner][name] then
          return methods[owner][name]
        end
        owner, seen = structs[owner] and structs[owner][1], seen + 1
      end
      -- Tipo desconocido o interfaz: vale si solo hay un método con ese nombre.
      local options = by_method[name] or {}
      return #options == 1 and options[1] or nil
    end

    function infer(node, env)
      local kind = node:type()
      if kind == "identifier" then
        return types[text(node, src)]
      elseif kind == "composite_literal" then
        return type_of(field(node, "type"), unit)
      elseif kind == "unary_expression" then
        return infer(field(node, "operand"), env)
      elseif kind == "parenthesized_expression" then
        return infer(children(node)[1], env)
      elseif kind == "selector_expression" then
        local owner = infer(field(node, "operand"), env)
        return owner and structs[owner] and structs[owner][text(field(node, "field"), src)]
      elseif kind == "call_expression" then
        local callee = field(node, "function")
        if callee:type() == "selector_expression" then
          local import = unit.imports[text(field(callee, "operand"), src)]
          if import and CONSTRUCTORS[import.base .. "." .. text(field(callee, "field"), src)] then
            return ROUTER
          end
        elseif text(callee, src) == "new" then
          local arg = children(field(node, "arguments"))[1]
          return arg and unit.dir .. "|" .. text(arg, src)
        end
        local fn = resolve(callee, env)
        return fn and fn.result
      end
    end

    --- Router al que apunta una expresión: nodo del grafo y prefijo acumulado.
    function router(node, env)
      local kind = node:type()
      if kind == "identifier" then
        local name = text(node, src)
        if env[name] then
          return env[name], ""
        elseif unit.imports[name] and unit.imports[name].base == "http" then
          return unit.dir .. "|http", ""
        end
      elseif kind == "selector_expression" then
        -- Campos como `s.router`: son del tipo, no de cada variable.
        local name = text(field(node, "field"), src)
        local owner = infer(field(node, "operand"), env)
        local is = infer(node, env)
        if is and is ~= ROUTER and is ~= "http.Handler" then
          return nil
        end
        return (owner or unit.dir) .. "." .. name, ""
      elseif kind == "call_expression" then
        local fn, args = field(node, "function"), children(field(node, "arguments"))
        if fn:type() == "selector_expression" then
          local name = text(field(fn, "field"), src)
          if name == "Group" or name == "PathPrefix" then
            local key, prefix = router(field(fn, "operand"), env)
            if key and args[1] and args[1]:type() ~= "func_literal" then
              return key, util.join(prefix, literal(args[1]) or util.unknown(text(args[1], src)))
            end
          elseif name == "With" or name == "Subrouter" or name == "Use" or name == "StrictSlash" then
            return router(field(fn, "operand"), env)
          end
        end
      end
    end

    --- Cuelga de `key` el router que da una expresión.
    ---@return boolean
    local function mount(key, node, prefix, env)
      local target, inner = router(node, env)
      if target then
        graph:edge(key, target, util.join(prefix, inner))
        return true
      elseif node:type() == "call_expression" then
        local callee, args = field(node, "function"), children(field(node, "arguments"))
        local fn = resolve(callee, env)
        if fn and fn.builds then
          graph:edge(key, fn.key, prefix)
          return true
        end
        -- http.StripPrefix("/api", mux), logging(mux), cors.New(...).Handler(mux)
        for _, arg in ipairs(args) do
          if arg:type() ~= "selector_expression" and mount(key, arg, prefix, env) then
            return true
          end
        end
      end
      return false
    end

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      graph:route(key, {
        method = method,
        path = path,
        handler = not handler and "" or handler:type() == "func_literal" and "closure" or util.short(
          text(handler, src)
        ),
        file = unit.file,
        line = line,
        col = col,
      })
    end

    --- Función que recibe un subrouter: un literal o una referencia.
    local function nested(key, prefix, node, env)
      if node:type() ~= "func_literal" then
        local fn = resolve(node, env)
        if fn and fn.params[1] then
          graph:edge(key, fn.key .. ":" .. fn.params[1].name, prefix)
          return true
        end
        return false
      end
      local param = children(field(node, "parameters"))[1]
      if not param or type_of(field(param, "type"), unit) ~= ROUTER then
        return false -- un middleware: Group("/v1", func(c fiber.Ctx) error {...})
      end
      local child = new_key()
      graph:edge(key, child, prefix)
      local inner = setmetatable({}, { __index = env })
      if param and field(param, "name") then
        inner[text(field(param, "name"), src)] = child
        types[text(field(param, "name"), src)] = ROUTER
      end
      visit(field(node, "body"), inner)
      return true
    end

    --- gorilla: junta `Path`, `Methods` y `HandlerFunc` en cualquier orden.
    local function builder(node, env)
      local list, handler, path, at, whole = nil, nil, nil, nil, false
      while node:type() == "call_expression" and field(node, "function"):type() == "selector_expression" do
        local fn, args = field(node, "function"), children(field(node, "arguments"))
        local name = text(field(fn, "field"), src)
        if (name == "HandleFunc" or name == "Handle") and #args == 2 then
          path, handler, at = literal(args[1]) or util.unknown(text(args[1], src)), args[2], args[1]
          node = field(fn, "operand")
          break
        elseif not BUILDER[name] then
          break
        elseif name == "Methods" then
          list = vim.tbl_map(verb, args)
        elseif name == "Handler" or name == "HandlerFunc" then
          handler = args[1]
        elseif (name == "Path" or name == "PathPrefix") and args[1] then
          path, at = literal(args[1]) or util.unknown(text(args[1], src)), args[1]
          whole = name == "PathPrefix"
        end
        node = field(fn, "operand")
      end
      local key, prefix = nil, nil
      if handler and path then
        key, prefix = router(node, env)
      end
      if not key then
        return false
      end
      if whole then
        if handler:type() == "call_expression" and mount(key, handler, util.join(prefix, path), env) then
          return true
        end
        path = util.join(path, "*")
      end
      for _, method in ipairs(list or { "ANY" }) do
        add(key, method, util.join(prefix, path), handler, at)
      end
      return true
    end

    --- Devuelve true si la llamada registra rutas y no hay que seguir dentro.
    local function route_call(node, env)
      local fn, args = field(node, "function"), children(field(node, "arguments"))
      if fn:type() ~= "selector_expression" then
        return false
      end
      local name, operand = text(field(fn, "field"), src), field(fn, "operand")
      if BUILDER[name] and builder(node, env) then
        return true
      end

      local key, prefix = router(operand, env)
      if not key then
        return false
      end
      local sure = infer(operand, env) == ROUTER
      local last = args[#args]
      --- Ruta de un argumento; si el router es seguro, aunque no se sepa leer.
      local function path_of(arg)
        return literal(arg) or (sure and util.unknown(text(arg, src)) or nil)
      end

      if (name == "Route" or name == "Group") and last then
        local prefix_arg = #args > 1 and path_of(args[1]) or ""
        if
          (last:type() == "func_literal" or name == "Route") and nested(key, util.join(prefix, prefix_arg), last, env)
        then
          return true
        end
      end
      if #args < 2 then
        return false
      end

      local first = literal(args[1])
      if (name == "Mount" or name == "Use") and (first or (sure and name == "Mount")) then
        return mount(key, args[2], util.join(prefix, path_of(args[1])), env)
      elseif name == "Match" or name == "Add" or ((name:find("^Handle") or name:find("^Method")) and #args >= 3) then
        -- Match([]string{"GET"}, "/x", h), Add("GET", "/x", h), Method("GET", "/x", h)
        local path = path_of(args[2])
        if not path or #args < 3 then
          return false
        end
        local list = { args[1] }
        if args[1]:type() == "composite_literal" then
          list = vim.tbl_map(function(item)
            return children(item)[1] or item
          end, children(field(args[1], "body")))
        end
        for _, item in ipairs(list) do
          add(key, verb(item), util.join(prefix, path), last, args[2])
        end
        return true
      elseif name == "Static" or name == "StaticFS" or name == "StaticFile" then
        if first then
          add(key, "GET", util.join(prefix, name == "StaticFile" and first or util.join(first, "*")), last, args[1])
        end
        return first ~= nil
      elseif name == "Handle" or name == "HandleFunc" then
        first = path_of(args[1])
        local method, path = (first or ""):match("^(%u+)%s+(.*)$")
        path = path or first
        if not path or not (path:find("/", 1, true) or path:find("‹", 1, true)) then
          return false
        end
        path = path:gsub("^[^/‹]+", "") -- host opcional: "example.com/x"
        -- Montar otro mux: Handle("/api/", http.StripPrefix("/api", mux))
        if name == "Handle" then
          local strip = args[2]:type() == "call_expression"
            and text(field(args[2], "function"), src):find("StripPrefix$") ~= nil
          if mount(key, args[2], strip and util.join(prefix, path) or prefix, env) then
            return true
          end
        end
        add(key, method or "ANY", util.join(prefix, path), last, args[1])
        return true
      end

      local method = METHODS[name:lower()]
      local path = method and path_of(args[1])
      if path and (path == "" or path:sub(1, 1) == "/" or sure) then
        add(key, method, util.join(prefix, path), last, args[1])
        return true
      end
      return false
    end

    --- Recorre lo que hay dentro de una llamada sin tratarla a ella.
    local function inside(node, env)
      if node:type() == "call_expression" then
        visit(field(node, "function"), env)
        visit(field(node, "arguments"), env)
      else
        visit(node, env)
      end
    end

    --- `v := expr` o `s.campo = expr`
    local function bind(left, value, env)
      local kind = left:type()
      local value_type = infer(value, env)
      local key, prefix = router(value, env)
      if kind == "identifier" then
        local name = text(left, src)
        types[name] = value_type or (key and ROUTER) or nil
        strings[name] = literal(value)
        if key and prefix == "" then
          env[name] = key
        elseif key then
          env[name] = new_key()
          graph:edge(key, env[name], prefix)
        else
          local fn = value:type() == "call_expression" and resolve(field(value, "function"), env)
          if (fn and fn.builds) or value_type == ROUTER or value_type == nil then
            env[name] = new_key()
            mount(env[name], value, "", env)
          else
            env[name] = false
          end
        end
      elseif kind == "selector_expression" then
        local target = router(left, env)
        if target and key and prefix == "" then
          graph:alias(target, key)
        elseif target and key then
          graph:edge(key, target, prefix)
        elseif target and value:type() == "call_expression" then
          mount(target, value, "", env)
        end
      end
    end

    function visit(node, env)
      local kind = node:type()
      if kind == "short_var_declaration" or kind == "assignment_statement" then
        local left, right = children(field(node, "left")), children(field(node, "right"))
        for i, value in ipairs(right) do
          -- Registrar encadenado: `r := chi.NewRouter().With(...)`
          local fn = value:type() == "call_expression" and resolve(field(value, "function"), env)
          if value:type() == "call_expression" and not (fn and fn.builds) and route_call(value, env) then
            env[text(left[i] or value, src)] = env[text(left[i] or value, src)]
          else
            inside(value, env)
            if left[i] then
              bind(left[i], value, env)
            end
          end
        end
        return
      elseif kind == "var_spec" or kind == "const_spec" then
        local values = children(field(node, "value"))
        for i, name in ipairs(node:field("name")) do
          if values[i] then
            inside(values[i], env)
            bind(name, values[i], env)
          elseif field(node, "type") then
            types[text(name, src)] = type_of(field(node, "type"), unit)
          end
        end
        return
      elseif kind == "composite_literal" then
        -- &Server{router: r}
        local owner = type_of(field(node, "type"), unit)
        for _, item in ipairs(children(field(node, "body"))) do
          local parts = item:type() == "keyed_element" and children(item) or {}
          local name = parts[1] and text(parts[1], src)
          local value = parts[2] and (children(parts[2])[1] or parts[2])
          if name and value and structs[owner] and structs[owner][name] == ROUTER then
            local key, prefix = router(value, env)
            if key and prefix == "" then
              graph:alias(owner .. "." .. name, key)
            end
          end
        end
      elseif kind == "return_statement" then
        for _, list in ipairs(children(node)) do
          for _, value in ipairs(list:type() == "expression_list" and children(list) or { list }) do
            if not (ctx.fn.builds and mount(ctx.fn.key, value, "", env)) then
              visit(value, env)
            else
              inside(value, env)
            end
          end
        end
        return
      elseif kind == "call_expression" then
        if route_call(node, env) then
          return
        end
        local target = resolve(field(node, "function"), env)
        if target then
          -- Pasar un router a otra función: users.Register(api)
          for i, arg in ipairs(children(field(node, "arguments"))) do
            local param = target.params[i]
            if param and param.type == ROUTER then
              local key, prefix = router(arg, env)
              if key then
                graph:edge(key, target.key .. ":" .. param.name, prefix)
              elseif arg:type() == "call_expression" then
                mount(ctx.fn.key .. "$", arg, "", env)
              end
            end
          end
          if target.builds then
            graph:edge(ctx.fn.key .. "$", target.key, "")
          end
        end
      end
      for _, child in ipairs(children(node)) do
        visit(child, env)
      end
    end

    local env = {}
    for _, param in ipairs(ctx.fn.params) do
      types[param.name] = param.type
      env[param.name] = param.type == ROUTER and (ctx.fn.key .. ":" .. param.name) or false
    end
    local receiver = ctx.fn.receiver
    if receiver and receiver.name then
      types[receiver.name] = receiver.type
      env[receiver.name] = false
    end
    visit(ctx.node, env)
  end

  return graph:resolve({
    framework = M.name,
    -- Un router recibido o devuelto que no se sabe dónde se monta.
    is_partial = function(key)
      local fn = fns[key]
      if fn then
        return fn.builds
      end
      local owner = key:match("^(.*@%d+):[%w_]+$")
      return owner ~= nil and fns[owner] ~= nil
    end,
  })
end

return M
