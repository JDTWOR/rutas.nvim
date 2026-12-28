--- Axum, incluidos OpenApiRouter y `routes!()` de utoipa-axum.
local Graph = require("rutas.graph")
local util = require("rutas.util")

local M = {
  name = "axum",
  lang = "rust",
  globs = { "*.rs" },
  pattern = [[axum|Router|utoipa|\.route\(|fn main|const \w+: &]],
  marker = [[\baxum\b]],
}

local METHODS = {
  get = "GET",
  post = "POST",
  put = "PUT",
  delete = "DELETE",
  patch = "PATCH",
  head = "HEAD",
  options = "OPTIONS",
  trace = "TRACE",
  connect = "CONNECT",
  any = "ANY",
}

local text, field, children = util.text, util.field, util.children

local function split(path)
  path = path:gsub("%s+", ""):gsub("::<.*>", "")
  return vim.split(path, "::", { plain = true, trimempty = true })
end

--- Expande `use a::{b, c as d, e::*}` a alias y comodines.
local function expand_use(str, prefix, uses, globs)
  str = vim.trim(str)
  local head, body = str:match("^(.-)(%b{})$")
  if body then
    local depth, start = 0, 2
    for i = 2, #body do
      local ch = body:sub(i, i)
      if ch == "{" then
        depth = depth + 1
      elseif ch == "}" and depth > 0 then
        depth = depth - 1
      elseif depth == 0 and (ch == "," or i == #body) then
        local item = body:sub(start, i - 1)
        if vim.trim(item) ~= "" then
          expand_use(item, prefix .. vim.trim(head), uses, globs)
        end
        start = i + 1
      end
    end
    return
  end
  local path, alias = str:match("^(.-)%s+as%s+([%w_]+)$")
  local segs = split(prefix .. (path or str))
  local last = segs[#segs]
  if last == "*" then
    segs[#segs] = nil
    globs[#globs + 1] = segs
  elseif last == "self" then
    segs[#segs] = nil
    uses[alias or segs[#segs] or ""] = segs
  elseif last then
    uses[alias or last] = segs
  end
end

--- Crate y módulo de un archivo, según el Cargo.toml más cercano.
local function locate(file, root, crates)
  local dir = vim.fs.dirname(file)
  local crate = vim.fs.root(file, "Cargo.toml") or root
  if crates[crate] == nil then
    local toml = util.read(crate .. "/Cargo.toml") or ""
    local name = toml:match('%[package%].-\n%s*name%s*=%s*"([^"]+)"')
    crates[crate] = name and (name:gsub("-", "_")) or false
  end
  local rel = file:sub(#crate + 2):gsub("%.rs$", "")
  local segs = vim.split(rel, "/", { plain = true })
  if segs[1] == "src" then
    table.remove(segs, 1)
    local last = segs[#segs]
    if last == "mod" or (#segs == 1 and (last == "main" or last == "lib")) then
      segs[#segs] = nil
    end
  end
  return crate, segs, dir
end

local function is_test(attrs)
  for _, attr in ipairs(attrs) do
    if attr:match("^#%[%s*cfg%(.*%f[%w]test%f[%W]") and not attr:find("not%s*%(%s*test") then
      return true
    end
    if attr:match("^#%[%s*[%w_:]*test%f[%W]") then
      return true
    end
  end
  return false
end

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
  local fns, by_name, consts, crates, bodies = {}, {}, {}, {}, {}

  -- ─── Primera pasada: funciones, imports y constantes ────
  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)
    if src then
      local crate, mod = locate(file, root, crates)

      local function collect(node, segs, scope, impl)
        local attrs = {}
        for child in node:iter_children() do
          local kind = child:type()
          if kind == "attribute_item" then
            attrs[#attrs + 1] = text(child, src)
          elseif child:named() and not kind:find("comment") then
            if kind == "use_declaration" then
              expand_use(text(field(child, "argument"), src), "", scope.uses, scope.globs)
            elseif kind == "const_item" or kind == "static_item" then
              local value = field(child, "value")
              if value and value:type():find("string_literal$") then
                consts[text(field(child, "name"), src)] = children(value)[1] and text(children(value)[1], src) or ""
              end
            elseif kind == "mod_item" and field(child, "body") and not is_test(attrs) then
              local inner = vim.list_extend({}, segs)
              inner[#inner + 1] = text(field(child, "name"), src)
              collect(field(child, "body"), inner, { uses = {}, globs = {} })
            elseif kind == "impl_item" and field(child, "body") then
              collect(field(child, "body"), segs, scope, split(text(field(child, "type"), src):gsub("<.*", ""))[1])
            elseif kind == "function_item" and not is_test(attrs) then
              local name = text(field(child, "name"), src)
              local path = vim.list_extend({}, segs)
              path[#path + 1] = impl
              path[#path + 1] = name
              local key = crate .. "|" .. table.concat(path, "::")
              while fns[key] do
                key = key .. "'"
              end
              local ret = field(child, "return_type")
              local line, col = util.pos(child)
              fns[key] = {
                key = key,
                name = name,
                path = path,
                crate = crate,
                router = ret ~= nil and text(ret, src):find("Router") ~= nil,
                api = openapi(attrs),
                file = file,
                line = line,
                col = col,
              }
              by_name[name] = by_name[name] or {}
              table.insert(by_name[name], fns[key])
              bodies[#bodies + 1] = {
                fn = fns[key],
                node = field(child, "body"),
                src = src,
                mod = segs,
                impl = impl,
                scope = scope,
              }
            end
            attrs = {}
          end
        end
      end

      collect(util.parse(src, "rust"), mod, { uses = {}, globs = {} })
    end
  end

  local crate_dirs = {}
  for dir, name in pairs(crates) do
    if name then
      crate_dirs[name] = dir
    end
  end

  -- ─── Resolución de `modulo::funcion` ────────────────────
  local function resolve(segs, ctx, depth)
    depth = depth or 0
    if #segs == 0 or depth > 8 then
      return nil
    end
    local crate = ctx.fn.crate

    local function at(base, rest, from, in_crate)
      local path = vim.list_extend({}, base)
      for i = from, #rest do
        path[#path + 1] = rest[i]
      end
      return fns[(in_crate or crate) .. "|" .. table.concat(path, "::")]
    end

    local head = segs[1]
    local found
    if head == "crate" then
      found = at({}, segs, 2)
    elseif head == "self" then
      found = at(ctx.mod, segs, 2)
    elseif head == "Self" and ctx.impl then
      found = at(vim.list_extend(vim.list_extend({}, ctx.mod), { ctx.impl }), segs, 2)
    elseif head == "super" then
      local base, i = vim.list_extend({}, ctx.mod), 1
      while segs[i] == "super" do
        base[#base] = nil
        i = i + 1
      end
      found = at(base, segs, i)
    else
      local use = ctx.scope.uses[head]
      if use and not (#use == 1 and use[1] == head) then
        local path = vim.list_extend(vim.list_extend({}, use), segs, 2)
        if table.concat(path, "::") ~= table.concat(segs, "::") then
          return resolve(path, ctx, depth + 1)
        end
      end
      found = at(ctx.mod, segs, 1) or at({}, segs, 1)
      if not found and crate_dirs[head] then
        found = at({}, segs, 2, crate_dirs[head])
        crate = crate_dirs[head]
      end
      for _, glob in ipairs(found and {} or ctx.scope.globs) do
        found = found
          or resolve(vim.list_extend(vim.list_extend({}, glob), segs), {
            fn = ctx.fn,
            mod = ctx.mod,
            impl = ctx.impl,
            scope = { uses = {}, globs = {} },
          }, depth + 1)
      end
    end
    if found then
      return found
    end

    -- Reexportaciones (`pub use`) y similares: solo si hay un único candidato.
    local parent = #segs > 1 and segs[#segs - 1] or nil
    local match
    for _, fn in ipairs(by_name[segs[#segs]] or {}) do
      local same = fn.crate == crate and (fn.router or fn.api)
      if parent and not vim.tbl_contains({ "crate", "self", "super", "Self" }, parent) and not crate_dirs[parent] then
        same = same and vim.tbl_contains(fn.path, parent)
      end
      if same then
        if match then
          return nil
        end
        match = fn
      end
    end
    return match
  end

  -- ─── Segunda pasada: cadenas de routers ─────────────────
  for _, ctx in ipairs(bodies) do
    tick()
    local src, env, versions = ctx.src, {}, 0

    local function literal(node)
      local kind = node:type()
      if kind:find("string_literal$") then
        local out = {}
        for _, part in ipairs(children(node)) do
          out[#out + 1] = text(part, src)
        end
        return table.concat(out)
      elseif kind == "reference_expression" then
        return literal(field(node, "value"))
      elseif kind == "identifier" or kind == "scoped_identifier" then
        local segs = split(text(node, src))
        return consts[segs[#segs]] or util.unknown(text(node, src))
      end
      return util.unknown(text(node, src))
    end

    local function callee(node)
      local fn = field(node, "function")
      if fn and fn:type() == "generic_function" then
        fn = field(fn, "function")
      end
      return fn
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
          for _, method in ipairs(handler and handler.api and handler.api.methods or {}) do
            graph:route(key, {
              method = method,
              path = util.join(prefix, handler.api.path, true),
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
      local fn = fns[key]
      return fn ~= nil and fn.router
    end,
  })
end

return M
