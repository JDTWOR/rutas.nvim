--- Lo común a los frameworks de Rust: módulos, imports, constantes y funciones.
local util = require("rutas.util")

local M = {}

M.METHODS = {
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

--- Lee los archivos y prepara la búsqueda de funciones por ruta de módulo.
---@param files string[]
---@param root string
---@param tick fun()
---@param is_target fun(fn: table): boolean  funciones que valen al buscar solo por nombre
function M.index(files, root, tick, is_target)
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
                returns = ret and text(ret, src) or "",
                attrs = attrs,
                file = file,
                line = line,
                col = col,
              }
              by_name[name] = by_name[name] or {}
              table.insert(by_name[name], fns[key])
              bodies[#bodies + 1] = {
                fn = fns[key],
                params = children(field(child, "parameters")),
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
      local same = fn.crate == crate and is_target(fn)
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

  --- Valor de una expresión de texto: literal, constante o `‹desconocido›`.
  local function literal(node, src)
    local kind = node:type()
    if kind:find("string_literal$") then
      local out = {}
      for _, part in ipairs(children(node)) do
        out[#out + 1] = text(part, src)
      end
      return table.concat(out)
    elseif kind == "reference_expression" then
      return literal(field(node, "value"), src)
    elseif kind == "identifier" or kind == "scoped_identifier" then
      local segs = split(text(node, src))
      return consts[segs[#segs]] or util.unknown(text(node, src))
    end
    return util.unknown(text(node, src))
  end

  return { fns = fns, bodies = bodies, resolve = resolve, literal = literal }
end

M.split = split

--- Función de una llamada, sin los tipos de `f::<T>()`.
function M.callee(node)
  local fn = field(node, "function")
  if fn and fn:type() == "generic_function" then
    fn = field(fn, "function")
  end
  return fn
end

--- Último nombre de una función: `web::get` -> `get`.
function M.last_name(node, src)
  if node:type() == "scoped_identifier" or node:type() == "field_expression" then
    node = field(node, "name") or field(node, "field")
  end
  return text(node, src)
end

--- Rutas en atributos, como `#[get("/x")]` en Actix y Rocket.
---@return { methods: string[], path: string }?
function M.http_attribute(attrs)
  for _, attr in ipairs(attrs) do
    local name, body = attr:match("^#%[%s*([%w_:]+)%s*%((.*)%)%s*%]$")
    name = name and name:match("[%w_]+$")
    local path = body and body:match('^%s*r?#*"([^"]*)"')
    if path and M.METHODS[name] then
      return { methods = { M.METHODS[name] }, path = path, ranked = body:find("rank%s*=") ~= nil }
    elseif path and name == "route" then
      local methods = {}
      for method in body:gmatch('method%s*=%s*"?(%u+)"?') do
        methods[#methods + 1] = method
      end
      return { methods = #methods > 0 and methods or { "ANY" }, path = path }
    end
  end
end

return M
