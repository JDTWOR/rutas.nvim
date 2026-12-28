--- Axum, incluidos OpenApiRouter y `routes!()` de utoipa-axum.
local Graph = require("rutas.graph")
local rust = require("rutas.rustlang")
local util = require("rutas.util")

local M = {
  name = "axum",
  lang = "rust",
  globs = { "*.rs" },
  pattern = [[axum|Router|utoipa|\.route\(|fn main|const \w+: &]],
  marker = [[\baxum\b]],
}

local METHODS = rust.METHODS

local text, field, children = util.text, util.field, util.children
local split, callee = rust.split, rust.callee

--- `#[utoipa::path(post, path = "/x")]` -> { methods, path }
local function openapi(attrs)
  for _, attr in ipairs(attrs) do
    local body = attr:match("^#%[%s*utoipa::path%s*%((.*)%)%s*%]$")
    if body then
      local methods = {}
      local group = body:match("method%s*%(([^)]*)%)")
      for word in (group or body:match("^%s*([%w_]+)") or ""):gmatch("[%w_]+") do
        methods[#methods + 1] = METHODS[word:lower()]
      end
      local path = body:match('%f[%w]path%s*=%s*"([^"]*)"')
      if #methods == 0 then
        methods[1] = METHODS[(body:match(",%s*(%l+)%s*[,)]") or "")]
      end
      if path and #methods > 0 then
        return { methods = methods, path = path }
      end
    end
  end
end

---@param files string[]
---@param root string
---@param tick fun()
function M.scan(files, root, tick)
  local graph = Graph.new()

  local function returns_router(fn)
    return fn.returns:find("Router") ~= nil
  end

  local index = rust.index(files, root, tick, function(fn)
    return returns_router(fn) or openapi(fn.attrs) ~= nil
  end)
  local resolve = index.resolve

  -- ─── Segunda pasada: cadenas de routers ─────────────────
  for _, ctx in ipairs(index.bodies) do
    tick()
    local src, env, versions = ctx.src, {}, 0

    local function literal(node)
      return index.literal(node, src)
    end

    --- Añade un método por cada `get(a).post(b)`.
    local function method_router(node, key, path, at)
      local count = 0
      local function add(method, handler, where)
        count = count + 1
        local line, col = util.pos(where)
        graph:route(key, {
          method = method,
          path = path,
          handler = handler,
          file = ctx.fn.file,
          line = line,
          col = col,
        })
      end
      local function walk(call)
        if call:type() ~= "call_expression" then
          return
        end
        local fn = callee(call)
        local name_node = fn
        if fn:type() == "field_expression" then
          walk(field(fn, "value"))
          name_node = field(fn, "field")
        elseif fn:type() == "scoped_identifier" then
          name_node = field(fn, "name")
        end
        local name = text(name_node, src)
        local args = children(field(call, "arguments"))
        local method = METHODS[(name:gsub("_service$", ""))]
        if method and args[1] then
          local handler = args[1]:type() == "closure_expression" and "closure" or util.short(text(args[1], src))
          add(method, handler, count == 0 and at or name_node)
        elseif (name == "on" or name == "on_service") and args[2] then
          for word in text(args[1], src):gmatch("MethodFilter::(%u+)") do
            add(word, util.short(text(args[2], src)), count == 0 and at or name_node)
          end
        end
      end
      walk(node)
      if count == 0 then
        add("ANY", util.short(text(node, src)), at)
      end
    end

    local visit

    local function bind(pattern, value)
      while pattern and pattern:type() ~= "identifier" do
        pattern = children(pattern)[1]
      end
      versions = versions + 1
      local key = ctx.fn.key .. "#" .. versions
      visit(value, key, "")
      if pattern then
        env[text(pattern, src)] = key
      end
    end

    local function method_call(node, fn, key, prefix)
      local name_node = field(fn, "field")
      local name = text(name_node, src)
      local args = children(field(node, "arguments"))
      visit(field(fn, "value"), key, prefix)

      if name == "route" and #args == 2 then
        method_router(args[2], key, util.join(prefix, literal(args[1]), true), args[1])
      elseif (name == "route_service" or name == "nest_service") and #args == 2 then
        local line, col = util.pos(args[1])
        local path = util.join(prefix, literal(args[1]), true)
        graph:route(key, {
          method = "ANY",
          path = name == "nest_service" and util.join(path, "*") or path,
          handler = util.short(text(args[2], src)),
          file = ctx.fn.file,
          line = line,
          col = col,
        })
      elseif name == "nest" and #args == 2 then
        visit(args[2], key, util.join(prefix, literal(args[1]), true))
      elseif (name == "merge" or name == "serve" or name == "fallback_service") and args[1] then
        visit(args[1], key, prefix)
      elseif name == "routes" and args[1] and args[1]:type() == "macro_invocation" then
        local list = text(args[1], src):match("^[%w_:]*routes!%s*[%(%[{](.*)[%)%]}]$") or ""
        for item in list:gmatch("[^,]+") do
          local handler = resolve(split(item), ctx)
          local api = handler and openapi(handler.attrs)
          for _, method in ipairs(api and api.methods or {}) do
            graph:route(key, {
              method = method,
              path = util.join(prefix, api.path, true),
              handler = handler.name,
              file = handler.file,
              line = handler.line,
              col = handler.col,
            })
          end
        end
      end
    end

    --- Recorre una expresión y cuelga de `key` los routers que contiene.
    function visit(node, key, prefix)
      local kind = node:type()
      if kind == "let_declaration" then
        if field(node, "value") then
          bind(field(node, "pattern"), field(node, "value"))
        end
      elseif kind == "assignment_expression" then
        bind(field(node, "left"), field(node, "right"))
      elseif kind == "identifier" then
        local var = env[text(node, src)]
        if var then
          graph:edge(key, var, prefix)
        end
      elseif kind == "call_expression" then
        local fn = callee(node)
        if fn:type() == "field_expression" then
          method_call(node, fn, key, prefix)
        else
          local target = (fn:type() == "identifier" or fn:type() == "scoped_identifier")
            and resolve(split(text(fn, src)), ctx)
          if target then
            graph:edge(key, target.key, prefix)
          end
          for _, arg in ipairs(children(field(node, "arguments"))) do
            visit(arg, key, prefix)
          end
        end
      elseif kind ~= "function_item" and kind ~= "macro_invocation" and kind ~= "field_expression" then
        for _, child in ipairs(children(node)) do
          visit(child, key, prefix)
        end
      end
    end

    if ctx.node then
      visit(ctx.node, ctx.fn.key, "")
    end
  end

  return graph:resolve({
    framework = M.name,
    collapse = true,
    -- Una función que devuelve un Router y nadie llama: se montará en algún sitio.
    is_partial = function(key)
      local fn = index.fns[key]
      return fn ~= nil and returns_router(fn)
    end,
  })
end

return M
