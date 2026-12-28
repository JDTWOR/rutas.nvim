--- FastAPI, Starlette y Flask (con MethodView y Flask-RESTful).
local Graph = require("rutas.graph")
local py = require("rutas.pymodules")
local util = require("rutas.util")

local M = {
  name = "python",
  lang = "python",
  globs = { "*.py" },
  marker = [[\b(fastapi|flask|starlette)\b]],
  -- También los archivos con constantes que puedan ser prefijos.
  pattern = [=[\b(fastapi|flask|flask_restful|flask_restx|starlette|APIRouter|Blueprint|include_router|register_blueprint|MethodView)\b|^\s*\w+\s*(:\s*[\w.\[\]]+\s*)?=\s*["']/]=],
}

local METHODS = {
  get = "GET",
  post = "POST",
  put = "PUT",
  delete = "DELETE",
  patch = "PATCH",
  head = "HEAD",
  options = "OPTIONS",
  websocket = "WS",
}

--- Clases que son routers. `app` son raíces: no hace falta montarlas en nada.
local ROUTERS = {
  FastAPI = { framework = "fastapi", app = true },
  Starlette = { framework = "fastapi", app = true },
  APIRouter = { framework = "fastapi", prefix = "prefix" },
  Flask = { framework = "flask", app = true },
  Blueprint = { framework = "flask", prefix = "url_prefix" },
  Api = { framework = "flask", prefix = "prefix", wraps = true },
  Namespace = { framework = "flask", prefix = "path" },
}

local text, field, children = util.text, util.field, util.children

local function router_class(name)
  name = name:match("[%w_]+$") or ""
  return ROUTERS[name] or (name:find("APIRouter$") and ROUTERS.APIRouter) or nil
end

local function each(node, fn)
  for _, child in ipairs(children(node)) do
    if fn(child) ~= false then
      each(child, fn)
    end
  end
end

function M.scan(files, root, tick)
  local graph = Graph.new()
  local units, by_file, routers, classes = {}, {}, {}, {}

  --- Lee un archivo una sola vez: imports, routers y clases con métodos HTTP.
  local function load(file)
    if by_file[file] ~= nil then
      return by_file[file]
    end
    local src = util.read(file)
    if not src then
      by_file[file] = false
      return false
    end
    local tree = util.parse(src, "python")
    local unit = { file = file, src = src, tree = tree, imports = py.imports(tree, src), pending = {} }
    by_file[file] = unit
    each(tree, function(node)
      if node:type() == "assignment" then
        local left, value = field(node, "left"), field(node, "right")
        if value and value:type() == "call" and (left:type() == "identifier" or left:type() == "attribute") then
          local class = router_class(text(field(value, "function"), src))
          local import = class and class.wraps and unit.imports[text(field(value, "function"), src)]
          if class and (not class.wraps or (import and import.module:find("^flask_rest"))) then
            local key = file .. "#" .. text(left, src)
            routers[key] = class
            unit.pending[#unit.pending + 1] = { key = key, class = class, call = value }
          end
        end
      elseif node:type() == "class_definition" then
        local list = {}
        for _, item in ipairs(children(field(node, "body"))) do
          local def = item:type() == "decorated_definition" and field(item, "definition") or item
          local name = def:type() == "function_definition" and METHODS[text(field(def, "name"), src)]
          if name then
            list[#list + 1] = name
          end
        end
        classes[text(field(node, "name"), src)] = list
      end
    end)
    return unit
  end

  for _, file in ipairs(files) do
    tick()
    units[#units + 1] = load(file) or nil
  end
  local constants = py.constants(units)

  --- Sigue `a.b.router` por los imports hasta el nodo de un router.
  ---@return string? key, table? class
  local function follow(file, name, depth)
    local unit = load(file)
    if not unit or depth > 8 then
      return nil
    end
    if routers[file .. "#" .. name] then
      return file .. "#" .. name
    end

    local function inside(module, rest)
      if not module then
        return nil
      elseif rest == "" then
        return nil
      end
      local key = module.file and follow(module.file, rest, depth + 1)
      if key or not module.dir then
        return key
      end
      -- Submódulo usado sin importarlo: `user.views.blueprint`
      local head, tail = rest:match("^([%w_]+)%.(.+)$")
      if head then
        return inside(py.find("." .. head, module.dir .. "/__init__.py", root), tail)
      end
    end

    -- El alias puede tener puntos (`import app.users`): se prueba el más largo.
    local alias, rest = name, ""
    while alias do
      local import = unit.imports[alias]
      if import then
        if not import.name then
          return inside(py.find(import.module, file, root), rest)
        end
        local sep = import.module:match("%.$") and "" or "."
        local found
        if rest ~= "" then
          found = inside(py.find(import.module .. sep .. import.name, file, root), rest)
        end
        return found or inside(py.find(import.module, file, root), import.name .. (rest ~= "" and "." .. rest or ""))
      end
      local head, tail = alias:match("^(.*)%.([%w_]+)$")
      rest = head and (tail .. (rest ~= "" and "." .. rest or "")) or rest
      alias = head
    end
  end

  local function string(node, src)
    return py.string(node, src, constants) or util.unknown(text(node, src))
  end

  -- Prefijos propios, cuando ya se conocen las constantes.
  for _, unit in pairs(by_file) do
    for _, item in ipairs(unit and unit.pending or {}) do
      local pos, named = py.args(item.call)
      local value = item.class.prefix and named(item.class.prefix, unit.src)
      if value and value:type() ~= "none" then
        graph.own[item.key] = string(value, unit.src)
      end
      if item.class.wraps and pos[1] then -- Api(app)
        local owner = follow(unit.file, text(pos[1], unit.src), 0)
        if owner then
          graph:edge(owner, item.key, "")
        end
      end
    end
  end

  for _, unit in ipairs(units) do
    tick()
    local src, file = unit.src, unit.file

    --- Router de una expresión. `scope` son los parámetros de la función actual,
    --- para `def init_app(app): ...`
    local function lookup(node, scope)
      local name = text(node, src)
      local key = follow(file, name, 0)
      if key or not scope or not scope[name] then
        return key
      end
      key = file .. "#" .. scope.id .. ":" .. name
      routers[key] = routers[key] or scope[name]
      return key
    end

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      graph:route(key, {
        method = method,
        path = path,
        handler = handler,
        file = file,
        line = line,
        col = col,
        framework = routers[key].framework,
      })
    end

    --- `methods=["GET", "POST"]`
    local function listed(node, default)
      local out = {}
      for word in (node and text(node, src) or ""):gmatch("[\"'](%a+)[\"']") do
        out[#out + 1] = word:upper()
      end
      return #out > 0 and out or default
    end

    --- @router.get("/x") y @app.route("/x", methods=["GET"])
    local function decorated(node, scope)
      local def = field(node, "definition")
      local handler = def and field(def, "name") and text(field(def, "name"), src) or ""
      for _, deco in ipairs(children(node)) do
        local call = deco:type() == "decorator" and children(deco)[1]
        local fn = call and call:type() == "call" and field(call, "function")
        if fn and fn:type() == "attribute" then
          local method = text(field(fn, "attribute"), src)
          if METHODS[method] or method == "route" or method == "api_route" then
            local key = lookup(field(fn, "object"), scope)
            if key then
              local pos, named = py.args(call)
              local target = pos[1] or named("path", src) or named("rule", src)
              local list = METHODS[method] and { METHODS[method] }
                or listed(named("methods", src), def:type() == "class_definition" and classes[handler] or { "GET" })
              for _, verb in ipairs(list) do
                add(key, verb, target and string(target, src) or "", handler, call)
              end
            end
          end
        end
      end
    end

    local function call(node, scope)
      local fn = field(node, "function")
      if fn:type() ~= "attribute" then
        return
      end
      local name, object = text(field(fn, "attribute"), src), field(fn, "object")
      local pos, named = py.args(node)

      if name == "include_router" or name == "register_blueprint" or name == "add_namespace" then
        local child = pos[1] and lookup(pos[1], scope)
        if child then
          local key = name == "include_router" and "prefix" or name == "add_namespace" and "path" or "url_prefix"
          local value = named(key, src)
          graph:edge(
            lookup(object, scope) or (file .. "#?"),
            child,
            value and string(value, src) or "",
            name ~= "include_router" and value ~= nil
          )
        end
      elseif name == "mount" and pos[2] then
        local key = lookup(object, scope)
        local child = key and lookup(pos[2], scope)
        if child then
          graph:edge(key, child, string(pos[1], src))
        elseif key and text(pos[2], src):find("StaticFiles") then
          add(key, "GET", util.join(string(pos[1], src), "*"), util.short(text(pos[2], src)), pos[1])
        end
      elseif name == "add_api_route" or name == "add_url_rule" or name == "add_api_websocket_route" then
        local key = lookup(object, scope)
        local path = pos[1] or named("path", src) or named("rule", src)
        local view = named("endpoint", src)
        if name == "add_url_rule" then
          view = named("view_func", src) or pos[3]
        else
          view = view or pos[2]
        end
        if key and path then
          local label = view and text(view, src):gsub("%.as_view%(.*$", "") or ""
          local default = name:find("websocket") and { "WS" } or classes[label:match("[%w_]*$")]
          if not default or #default == 0 then
            default = { "GET" }
          end
          for _, method in ipairs(listed(named("methods", src), default)) do
            add(key, method, string(path, src), util.short(label), path)
          end
        end
      elseif name == "add_resource" and pos[2] then
        local key = lookup(object, scope)
        local class = text(pos[1], src)
        local list = classes[class:match("[%w_]*$")] or {}
        for i = 2, key and #pos or 0 do
          for _, method in ipairs(#list > 0 and list or { "ANY" }) do
            add(key, method, string(pos[i], src), class, pos[i])
          end
        end
      end
    end

    --- Parámetros de una función que por tipo o nombre son una app o un router.
    local function parameters(node, scope)
      local inner = setmetatable({ id = text(field(node, "name"), src) }, { __index = scope })
      for _, param in ipairs(children(field(node, "parameters"))) do
        local kind = param:type()
        local name = kind == "identifier" and param or (kind == "typed_parameter" and children(param)[1]) or nil
        if name then
          local label = text(name, src)
          local annotation = field(param, "type")
          local class = annotation and router_class(text(annotation, src))
          if not class and not annotation and label == "app" then
            class = src:find("fastapi") and ROUTERS.FastAPI or ROUTERS.Flask
          end
          inner[label] = class
        end
      end
      return inner
    end

    local function visit(node, scope)
      for _, child in ipairs(children(node)) do
        local kind = child:type()
        if kind == "decorated_definition" then
          decorated(child, scope)
        elseif kind == "call" then
          call(child, scope)
        end
        visit(child, kind == "function_definition" and parameters(child, scope) or scope)
      end
    end
    visit(unit.tree, nil)
  end

  return graph:resolve({
    framework = M.name,
    is_partial = function(key)
      return routers[key] ~= nil and not routers[key].app
    end,
  })
end

return M
