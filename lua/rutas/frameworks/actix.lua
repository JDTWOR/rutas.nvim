--- Actix Web: atributos, `scope`, `resource`, `configure` y `route`.
local Graph = require("rutas.graph")
local rust = require("rutas.rustlang")
local util = require("rutas.util")

local M = {
  name = "actix",
  lang = "rust",
  globs = { "*.rs" },
  marker = [[\bactix_web\b]],
  pattern = [[actix_web|ServiceConfig|web::|HttpServer|Scope|const \w+: &]],
}

local text, field, children = util.text, util.field, util.children
local callee, last_name = rust.callee, rust.last_name

function M.scan(files, root, tick)
  local graph = Graph.new()
  local registered = {}
  local index = rust.index(files, root, tick, function(fn)
    return rust.http_attribute(fn.attrs) ~= nil or fn.returns:find("Scope") ~= nil or fn.returns:find("Resource") ~= nil
  end)

  for _, ctx in ipairs(index.bodies) do
    tick()
    local src, env, versions = ctx.src, {}, 0
    local visit

    local function new_key()
      versions = versions + 1
      return ctx.fn.key .. "#" .. versions
    end

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      graph:route(key, {
        method = method,
        path = path,
        handler = handler and (handler:type() == "closure_expression" and "closure" or util.short(text(handler, src)))
          or "",
        file = ctx.fn.file,
        line = line,
        col = col,
      })
    end

    --- `web::get().guard(...).to(handler)` -> método, handler
    local function route_spec(node)
      local method, handler = "ANY", nil
      while node and node:type() == "call_expression" do
        local fn = callee(node)
        local name, args = last_name(fn, src), children(field(node, "arguments"))
        if name == "to" then
          handler = args[1]
        elseif rust.METHODS[name] and #args == 0 then
          method = rust.METHODS[name]
        elseif name == "method" and args[1] then
          method = text(args[1], src):match("(%u+)$") or method
        end
        node = fn:type() == "field_expression" and field(fn, "value") or nil
      end
      return method, handler
    end

    --- Registra una función con `#[get("/x")]`.
    local function handler_fn(node, key, prefix)
      local fn = index.resolve(rust.split(text(node, src)), ctx)
      local http = fn and rust.http_attribute(fn.attrs)
      if http then
        registered[fn.key] = true
        for _, method in ipairs(http.methods) do
          graph:route(key, {
            method = method,
            path = util.join(prefix, http.path),
            handler = fn.name,
            file = fn.file,
            line = fn.line,
            col = fn.col,
          })
        end
      end
      return http ~= nil
    end

    --- Función o closure de `.configure(...)`.
    local function configure(node, key, prefix)
      if node:type() == "closure_expression" then
        local param = children(field(node, "parameters"))[1]
        local child = new_key()
        graph:edge(key, child, prefix)
        if param then
          env[text(param, src):match("^[%w_]+")] = child
        end
        visit(field(node, "body"), key, prefix)
      elseif node:type() == "identifier" or node:type() == "scoped_identifier" then
        local fn = index.resolve(rust.split(text(node, src)), ctx)
        if fn then
          graph:edge(key, fn.key .. ":cfg", prefix)
        end
      end
    end

    --- Evalúa una cadena. Devuelve dónde cuelga lo que se le añada después.
    ---@return string key, string prefix, string? kind
    local function eval(node, key, prefix)
      local kind = node:type()
      if kind == "identifier" and env[text(node, src)] then
        return env[text(node, src)], "", nil
      elseif kind ~= "call_expression" then
        visit(node, key, prefix)
        return key, prefix, nil
      end

      local fn, args = callee(node), children(field(node, "arguments"))
      local name = last_name(fn, src)
      if fn:type() ~= "field_expression" then
        if (name == "scope" or name == "resource") and #args == 1 then
          return key, util.join(prefix, index.literal(args[1], src)), name
        end
        local target = (fn:type() == "identifier" or fn:type() == "scoped_identifier")
          and index.resolve(rust.split(text(fn, src)), ctx)
        if target then
          graph:edge(key, target.key, prefix)
          -- Llamada directa: `rutas(&mut cfg)`
          for _, arg in ipairs(args) do
            local cfg = env[(text(arg, src):gsub("^&mut%s+", ""))]
            if cfg then
              graph:edge(cfg, target.key .. ":cfg", "")
            end
          end
        end
        for _, arg in ipairs(args) do
          visit(arg, key, prefix)
        end
        return key, prefix, nil
      end

      local owner, base, what = eval(field(fn, "value"), key, prefix)
      local at = field(fn, "field")
      if name == "service" and args[1] then
        for _, item in ipairs(args[1]:type() == "tuple_expression" and children(args[1]) or { args[1] }) do
          local simple = item:type() == "identifier" or item:type() == "scoped_identifier"
          if simple and env[text(item, src)] then
            graph:edge(owner, env[text(item, src)], base)
          elseif not (simple and handler_fn(item, owner, base)) then
            eval(item, owner, base)
          end
        end
      elseif name == "configure" and args[1] then
        configure(args[1], owner, base)
      elseif name == "route" and #args == 2 then
        local method, handler = route_spec(args[2])
        add(owner, method, util.join(base, index.literal(args[1], src)), handler, args[1])
      elseif what == "resource" then
        if name == "route" and args[1] then
          local method, handler = route_spec(args[1])
          add(owner, method, base, handler, at)
        elseif name == "to" and args[1] then
          add(owner, "ANY", base, args[1], at)
        elseif rust.METHODS[name] and args[1] then
          add(owner, rust.METHODS[name], base, args[1], at)
        end
      elseif not what then
        for _, arg in ipairs(args) do
          visit(arg, owner, base)
        end
      end
      return owner, base, what
    end

    function visit(node, key, prefix)
      local kind = node:type()
      if kind == "let_declaration" then
        local value, pattern = field(node, "value"), field(node, "pattern")
        if value then
          local child = new_key()
          eval(value, child, "")
          env[text(pattern, src):match("([%w_]+)%s*$") or ""] = child
        end
      elseif kind == "identifier" then
        if env[text(node, src)] then
          graph:edge(key, env[text(node, src)], prefix)
        end
      elseif kind == "call_expression" then
        eval(node, key, prefix)
      elseif kind ~= "function_item" and kind ~= "macro_invocation" and kind ~= "field_expression" then
        for _, child in ipairs(children(node)) do
          visit(child, key, prefix)
        end
      end
    end

    for _, param in ipairs(ctx.params) do
      local name, type_name = text(param, src):match("([%w_]+)%s*:%s*(.*)$")
      if name and type_name:find("ServiceConfig") then
        env[name] = ctx.fn.key .. ":cfg"
        ctx.fn.configures = true
      end
    end
    if ctx.node then
      visit(ctx.node, ctx.fn.key, "")
    end
  end

  -- Handlers con atributo que nadie registra a la vista.
  for key, fn in pairs(index.fns) do
    local http = not registered[key] and rust.http_attribute(fn.attrs)
    for _, method in ipairs(http and http.methods or {}) do
      graph:route(key .. "?", {
        method = method,
        path = util.join("", http.path),
        handler = fn.name,
        file = fn.file,
        line = fn.line,
        col = fn.col,
        partial = true,
      })
    end
  end

  return graph:resolve({
    framework = M.name,
    is_partial = function(key)
      local fn = index.fns[(key:gsub(":cfg$", ""))]
      return fn ~= nil and (key:find(":cfg$") ~= nil or fn.returns:find("Scope") ~= nil)
    end,
  })
end

return M
