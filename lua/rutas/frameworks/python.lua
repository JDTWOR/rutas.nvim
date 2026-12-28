--- FastAPI, Starlette (decoradores) y Flask.
local Graph = require("rutas.graph")
local py = require("rutas.pymodules")
local util = require("rutas.util")

local M = {
  name = "python",
  lang = "python",
  globs = { "*.py" },
  pattern = [[\b(fastapi|flask|APIRouter|Blueprint|include_router|register_blueprint)\b]],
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

local ROUTERS = { FastAPI = "fastapi", APIRouter = "fastapi", Flask = "flask", Blueprint = "flask" }

local text, field, children = util.text, util.field, util.children

function M.scan(files, root, tick)
  local graph = Graph.new()
  local find = py.index(files, root)
  local routers, trees = {}, {}

  local function each(node, fn)
    for _, child in ipairs(children(node)) do
      fn(child)
      each(child, fn)
    end
  end

  -- Primera pasada: qué variables son routers y con qué prefijo.
  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)
    if src then
      local tree = util.parse(src, "python")
      trees[#trees + 1] = { file = file, src = src, tree = tree, imports = py.imports(tree, src) }
      each(tree, function(node)
        local value = node:type() == "assignment" and field(node, "right")
        if value and value:type() == "call" and field(node, "left"):type() == "identifier" then
          local class = text(field(value, "function"), src):match("[%w_]+$")
          if ROUTERS[class] then
            local key = file .. "#" .. text(field(node, "left"), src)
            local _, named = py.args(value)
            local prefix = named(class == "Blueprint" and "url_prefix" or "prefix", src)
            routers[key] = { class = class, framework = ROUTERS[class] }
            graph.own[key] = prefix and (py.string(prefix, src) or util.unknown(text(prefix, src))) or nil
          end
        end
      end)
    end
  end

  for _, ctx in ipairs(trees) do
    tick()
    local src = ctx.src

    --- `router`, `users.router` o `paquete.users.router` -> nodo del grafo
    local function lookup(node)
      local name = text(node, src)
      if routers[ctx.file .. "#" .. name] then
        return ctx.file .. "#" .. name
      end
      local function through(import, attr)
        local seen = 0
        while import and seen < 5 do
          seen = seen + 1
          -- `from paquete import modulo` + `modulo.router`
          if import.name and attr then
            local sep = import.module:match("%.$") and "" or "."
            local file = find(import.module .. sep .. import.name, ctx.file)
            if file and routers[file .. "#" .. attr] then
              return file .. "#" .. attr
            end
          end
          local file = find(import.module, ctx.file)
          local var = import.name or attr
          if file and var then
            if routers[file .. "#" .. var] then
              return file .. "#" .. var
            end
            -- Reexportado desde un __init__.py
            local other = vim.iter(trees):find(function(item)
              return item.file == file
            end)
            local again = other and other.imports[var]
            if again and again.module:sub(1, 1) == "." then
              local target = find(again.module, file)
              if target and routers[target .. "#" .. (again.name or "")] then
                return target .. "#" .. again.name
              end
            end
          end
          return nil
        end
      end
      if ctx.imports[name] then
        return through(ctx.imports[name])
      end
      local module, attr = name:match("^(.*)%.([%w_]+)$")
      return module and ctx.imports[module] and through(ctx.imports[module], attr) or nil
    end

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      graph:route(key, {
        method = method,
        path = path,
        handler = handler,
        file = ctx.file,
        line = line,
        col = col,
        framework = routers[key].framework,
      })
    end

    --- @router.get("/x") y @app.route("/x", methods=["GET"])
    local function decorated(node)
      local def = field(node, "definition")
      local handler = def and field(def, "name") and text(field(def, "name"), src) or ""
      for _, deco in ipairs(children(node)) do
        local call = deco:type() == "decorator" and children(deco)[1]
        local fn = call and call:type() == "call" and field(call, "function")
        if fn and fn:type() == "attribute" then
          local key = lookup(field(fn, "object"))
          local verb = text(field(fn, "attribute"), src)
          if key and (METHODS[verb] or verb == "route" or verb == "api_route") then
            local pos, named = py.args(call)
            local target = pos[1] or named("path", src) or named("rule", src)
            local path = target and (py.string(target, src) or util.unknown(text(target, src))) or ""
            local methods = { METHODS[verb] or "GET" }
            local list = not METHODS[verb] and named("methods", src)
            if list then
              methods = {}
              for word in text(list, src):gmatch("%a+") do
                methods[#methods + 1] = word:upper()
              end
            end
            for _, method in ipairs(methods) do
              add(key, method, path, handler, call)
            end
          end
        end
      end
    end

    each(ctx.tree, function(node)
      if node:type() == "decorated_definition" then
        decorated(node)
      elseif node:type() == "call" and field(node, "function"):type() == "attribute" then
        local fn = field(node, "function")
        local name = text(field(fn, "attribute"), src)
        if name == "include_router" or name == "register_blueprint" then
          local pos, named = py.args(node)
          local parent, child = lookup(field(fn, "object")), pos[1] and lookup(pos[1])
          if child then
            local flask = name == "register_blueprint"
            local value = named(flask and "url_prefix" or "prefix", src)
            local prefix = value and (py.string(value, src) or util.unknown(text(value, src))) or ""
            graph:edge(parent or (ctx.file .. "#?"), child, prefix, flask and value ~= nil)
          end
        end
      end
    end)
  end

  return graph:resolve({
    framework = M.name,
    is_partial = function(key)
      local router = routers[key]
      return router ~= nil and (router.class == "APIRouter" or router.class == "Blueprint")
    end,
  })
end

return M
