--- Rocket: atributos, `routes![]` y `mount`.
local Graph = require("rutas.graph")
local rust = require("rutas.rustlang")
local util = require("rutas.util")

local M = {
  name = "rocket",
  lang = "rust",
  globs = { "*.rs" },
  marker = [[\brocket::|extern crate rocket]],
  pattern = [[rocket|routes!|Route\b|const \w+: &]],
}

local text, field, children = util.text, util.field, util.children

function M.scan(files, root, tick)
  local graph = Graph.new()
  local registered = {}
  local index = rust.index(files, root, tick, function(fn)
    return rust.http_attribute(fn.attrs) ~= nil or fn.returns:find("Route") ~= nil
  end)

  local function add(key, fn, prefix, partial)
    local http = rust.http_attribute(fn.attrs)
    for _, method in ipairs(http and http.methods or {}) do
      graph:route(key, {
        method = method,
        path = util.join(prefix, (http.path:gsub("%?.*$", "")), true),
        handler = fn.name,
        file = fn.file,
        line = fn.line,
        col = fn.col,
        partial = partial,
        ranked = http.ranked,
      })
    end
  end

  for _, ctx in ipairs(index.bodies) do
    tick()
    local src, env, versions = ctx.src, {}, 0

    local function visit(node, key, prefix)
      local kind = node:type()
      if kind == "let_declaration" and field(node, "value") then
        versions = versions + 1
        local child = ctx.fn.key .. "#" .. versions
        visit(field(node, "value"), child, "")
        env[text(field(node, "pattern"), src):match("([%w_]+)%s*$") or ""] = child
      elseif kind == "identifier" then
        if env[text(node, src)] then
          graph:edge(key, env[text(node, src)], prefix)
        end
      elseif kind == "macro_invocation" then
        local name, list = text(node, src):match("^([%w_:]+)!%s*[%(%[{](.*)[%)%]}]$")
        if name and name:find("routes$") then
          for item in list:gsub("//[^\n]*", ""):gmatch("[^,]+") do
            local fn = index.resolve(rust.split(item), ctx)
            if fn then
              registered[fn.key] = true
              add(key, fn, prefix)
            end
          end
        end
      elseif kind == "call_expression" then
        local fn, args = rust.callee(node), children(field(node, "arguments"))
        if fn:type() == "field_expression" then
          visit(field(fn, "value"), key, prefix)
          if text(field(fn, "field"), src) == "mount" and #args == 2 then
            local path = util.join(prefix, index.literal(args[1], src), true)
            if text(args[2], src):find("FileServer") then
              local line, col = util.pos(args[1])
              graph:route(key, {
                method = "GET",
                path = util.join(path, "*"),
                handler = util.short(text(args[2], src)),
                file = ctx.fn.file,
                line = line,
                col = col,
              })
            else
              visit(args[2], key, path)
            end
            return
          end
        elseif fn:type() == "identifier" or fn:type() == "scoped_identifier" then
          local target = index.resolve(rust.split(text(fn, src)), ctx)
          if target then
            graph:edge(key, target.key, prefix)
          end
        end
        for _, arg in ipairs(args) do
          visit(arg, key, prefix)
        end
      elseif kind ~= "function_item" and kind ~= "field_expression" then
        for _, child in ipairs(children(node)) do
          visit(child, key, prefix)
        end
      end
    end

    if ctx.node then
      visit(ctx.node, ctx.fn.key, "")
    end
  end

  for key, fn in pairs(index.fns) do
    if not registered[key] then
      add(key .. "?", fn, "", true)
    end
  end

  return graph:resolve({
    framework = M.name,
    collapse = true,
    is_partial = function(key)
      local fn = index.fns[key]
      return fn ~= nil and fn.returns:find("Route%f[%W]") ~= nil
    end,
  })
end

return M
