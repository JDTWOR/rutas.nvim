--- Express, Hono y Fastify: comparten la forma `router.get("/x", handler)`.
local Graph = require("rutas.graph")
local js = require("rutas.jslang")
local util = require("rutas.util")

local M = {
  name = "express",
  lang = js.langs,
  globs = js.globs,
  marker = [[['"](express|hono|@hono/[\w-]+|fastify)['"]|npm:(express|hono)]],
  pattern = [[express|hono|Hono|[fF]astify|[rR]outer|\b(export|exports|require)\b.*]],
}

local METHODS = {
  get = "GET",
  post = "POST",
  put = "PUT",
  delete = "DELETE",
  patch = "PATCH",
  options = "OPTIONS",
  head = "HEAD",
  all = "ANY",
}

local FUNCTIONS = {
  function_declaration = true,
  function_expression = true,
  ["function"] = true,
  arrow_function = true,
  method_definition = true,
}

local text, field, children = util.text, util.field, util.children

function M.scan(files, root, tick)
  local graph = Graph.new()
  local mods = {}
  -- Qué se sabe de cada nodo: { framework, partial }
  local info = {}

  -- ─── Primera pasada: imports, exports y valores sueltos ─
  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)
    if src then
      mods[file] = {
        file = file,
        src = src,
        tree = util.parse(src, js.lang(file)),
        imports = {},
        exports = {},
        stars = {},
        values = {},
        functions = {},
      }
    end
  end

  local function required(node, src)
    if node and node:type() == "call_expression" and text(field(node, "function"), src) == "require" then
      return js.string(children(field(node, "arguments"))[1], src)
    end
  end

  for _, mod in pairs(mods) do
    tick()
    local src = mod.src

    local function export(name, node)
      local kind = node:type()
      if kind == "identifier" or kind == "shorthand_property_identifier" then
        mod.exports[name] = { name = text(node, src) }
      else
        mod.exports[name] = { name = "@" .. name, node = node }
      end
    end

    local function declare(node, exported)
      for _, item in ipairs(children(node)) do
        if item:type() == "variable_declarator" then
          local name, value = field(item, "name"), field(item, "value")
          local source = required(value, src)
          if name:type() == "identifier" then
            if source then
              mod.imports[text(name, src)] = { source = source, name = "*" }
            elseif value then
              mod.values[text(name, src)] = value
            end
            if exported then
              mod.exports[text(name, src)] = { name = text(name, src) }
            end
          elseif source then
            for _, part in ipairs(children(name)) do
              local key, alias = part, part
              if part:type() == "pair_pattern" then
                key, alias = field(part, "key"), field(part, "value")
              end
              mod.imports[text(alias, src)] = { source = source, name = text(key, src) }
            end
          end
        end
      end
    end

    for _, node in ipairs(children(mod.tree)) do
      local kind = node:type()
      if kind == "import_statement" and field(node, "source") then
        local source = js.string(field(node, "source"), src)
        for _, clause in ipairs(children(node)) do
          for _, item in ipairs(clause:type() == "import_clause" and children(clause) or {}) do
            if item:type() == "identifier" then
              mod.imports[text(item, src)] = { source = source, name = "default" }
            elseif item:type() == "namespace_import" then
              mod.imports[text(children(item)[1], src)] = { source = source, name = "*" }
            else
              for _, part in ipairs(children(item)) do
                local name = field(part, "name")
                if name then
                  mod.imports[text(field(part, "alias") or name, src)] = { source = source, name = text(name, src) }
                end
              end
            end
          end
        end
      elseif kind == "export_statement" then
        local source = js.string(field(node, "source"), src)
        local declaration, value = field(node, "declaration"), field(node, "value")
        if value then
          export("default", value)
        elseif declaration then
          local name = field(declaration, "name")
          if name then
            local label = text(name, src)
            local default = text(node, src):match("^export%s+default%f[%W]")
            mod.exports[default and "default" or label] = { name = label }
          else
            declare(declaration, true)
          end
        else
          local clause = children(node)[1]
          if clause and clause:type() == "export_clause" then
            for _, part in ipairs(children(clause)) do
              local name = text(field(part, "name"), src)
              local alias = field(part, "alias") and text(field(part, "alias"), src) or name
              mod.exports[alias] = { name = name, source = source }
            end
          elseif source then
            mod.stars[#mod.stars + 1] = source
          end
        end
      elseif kind == "lexical_declaration" or kind == "variable_declaration" then
        declare(node, false)
      elseif kind == "expression_statement" and children(node)[1]:type() == "assignment_expression" then
        local assignment = children(node)[1]
        local left, right = text(field(assignment, "left"), src), field(assignment, "right")
        local name = left:match("^module%.exports%.([%w_$]+)$") or left:match("^exports%.([%w_$]+)$")
        if name then
          export(name, right)
        elseif left == "module.exports" or left:match("^exports%s*=%s*module%.exports$") then
          if right:type() == "object" then
            for _, pair in ipairs(children(right)) do
              if pair:type() == "pair" then
                export(text(field(pair, "key"), src), field(pair, "value"))
              elseif pair:type() == "shorthand_property_identifier" then
                export(text(pair, src), pair)
              end
            end
          else
            export("default", right)
          end
        end
      end
    end
  end

  --- Archivo y nombre local de lo que exporta un módulo.
  local function exported(source, name, from, depth)
    local file = js.find(source, from, root, mods)
    local mod = file and mods[file]
    if not mod or depth > 6 then
      return nil
    end
    -- `require("./x")` da el módulo entero, que suele ser su único export.
    local item = mod.exports[name == "*" and "default" or name]
    if item and item.source then
      return exported(item.source, item.name, file, depth + 1)
    elseif item then
      local import = mod.imports[item.name]
      if import then
        return exported(import.source, import.name, file, depth + 1)
      end
      return file, item.name
    end
    for _, star in ipairs(mod.stars) do
      local found, label = exported(star, name, file, depth + 1)
      if found then
        return found, label
      end
    end
    return nil, nil, mod
  end

  -- ─── Segunda pasada: routers ────────────────────────────
  local order = vim.tbl_keys(mods)
  table.sort(order)
  for _, file in ipairs(order) do
    tick()
    local mod = mods[file]
    local src, versions = mod.src, 0
    local eval, visit, enter

    local function string(node, sure)
      local value = js.string(node, src)
      if value then
        return value
      end
      if node:type() == "identifier" then
        local name = text(node, src)
        value = js.string(mod.values[name], src)
        if not value and mod.imports[name] then
          local other, label = exported(mod.imports[name].source, mod.imports[name].name, file, 0)
          value = other and js.string(mods[other].values[label], mods[other].src)
        end
      elseif node:type() == "binary_expression" then
        local left, right = string(field(node, "left"), sure), string(field(node, "right"), sure)
        value = left and right and left .. right
      end
      return value or (sure and util.unknown(text(node, src)) or nil)
    end

    --- Rutas de un argumento: un texto o una lista de textos.
    local function paths(node)
      if node:type() ~= "array" then
        return { string(node, true) }
      end
      return vim.tbl_map(function(item)
        return string(item, true)
      end, children(node))
    end

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      local label = ""
      if handler then
        label = FUNCTIONS[handler:type()] and "closure" or util.short(text(handler, src))
      end
      graph:route(key, {
        method = method,
        path = path,
        handler = label,
        file = file,
        line = line,
        col = col,
        framework = info[graph:find(key)] and info[graph:find(key)].framework,
      })
    end

    --- Clase del constructor de una expresión: express(), Router(), new Hono()
    local function constructor(node)
      local kind = node:type()
      local target = kind == "new_expression" and field(node, "constructor") or field(node, "function")
      if not target then
        return nil
      end
      local name = text(target, src)
      local import = mod.imports[name:match("^[%w_$]+")]
      local source = import and import.source or ""
      if source == "fastify" or name:match("^require%(['\"]fastify['\"]%)$") then
        return { framework = "fastify" }
      elseif kind == "new_expression" then
        if name:find("Hono$") and (source:find("hono") or source == "") then
          return { framework = "hono" }
        end
      elseif name == "express" or name == "express.default" then
        return { framework = "express" }
      elseif name:match("^[%w_$]*%.?Router$") and (source == "express" or name == "express.Router") then
        return { framework = "express", partial = true }
      end
      if name:match("Router$") and source == "express" then
        return { framework = "express", partial = true }
      end
    end

    --- Nodo de un nombre: variable local, de módulo o importada.
    local function lookup(name, env)
      if env[name] ~= nil then
        return env[name] or nil
      end
      local import = mod.imports[name]
      if import then
        local other, label = exported(import.source, import.name, file, 0)
        return other and (other .. "@" .. label) or nil
      end
      local value = mod.values[name]
      if value or mod.functions[name] then
        return file .. "@" .. name
      end
    end

    local function mount(owner, path, args, env, from)
      for i = from, #args do
        local kind = args[i]:type()
        if
          kind == "identifier"
          or kind == "call_expression"
          or kind == "member_expression"
          or kind == "new_expression"
        then
          local child, inner = eval(args[i], env)
          if child then
            graph:edge(owner, child, util.join(path, inner or ""))
          end
        end
      end
    end

    --- Valor de una clave en un objeto literal.
    local function property_of(object, name)
      for _, pair in ipairs(object and object:type() == "object" and children(object) or {}) do
        local key = field(pair, "key") or field(pair, "name")
        if key and text(key, src) == name then
          return field(pair, "value") or pair
        end
      end
    end

    --- Plugin de Fastify: recibe la instancia como primer parámetro.
    local function plugin(node, env)
      if FUNCTIONS[node:type()] then
        versions = versions + 1
        local id = file .. "#" .. versions
        enter(node, env, id)
        return id
      elseif node:type() == "call_expression" and #children(field(node, "arguments")) > 0 then
        local fn, first = field(node, "function"), children(field(node, "arguments"))[1]
        if fn:type() == "import" then -- register(import("./rutas.js"))
          local other, label = exported(js.string(first, src) or "", "default", file, 0)
          return other and (other .. "@" .. label)
        end
        return plugin(first, env) -- fp(plugin)
      elseif node:type() == "identifier" or node:type() == "member_expression" then
        return (eval(node, env))
      end
    end

    --- @fastify/autoload: cada carpeta es un prefijo.
    local function autoload(owner, options, prefix)
      local dir = property_of(options, "dir")
      local parts = {}
      for part in (dir and text(dir, src) or ""):gmatch("[\"']([^\"']+)[\"']") do
        parts[#parts + 1] = part
      end
      if #parts == 0 then
        return
      end
      local base = vim.fs.normalize(vim.fs.dirname(file) .. "/" .. table.concat(parts, "/"))
      for other, target in pairs(mods) do
        local item = target.exports.default
        local folder = vim.fs.relpath(base, vim.fs.dirname(other))
        if item and folder then
          local path = folder == "." and "" or ("/" .. folder):gsub("/_", "/:")
          graph:edge(owner, other .. "@" .. item.name .. ":1", util.join(prefix, path))
        end
      end
    end

    --- Router que da una expresión, registrando de paso lo que se encadena.
    ---@return string? key, string prefix, string? kind
    function eval(node, env, want)
      local kind = node:type()
      if kind == "identifier" then
        return lookup(text(node, src), env), ""
      elseif kind == "parenthesized_expression" or kind == "as_expression" or kind == "await_expression" then
        return eval(children(node)[1], env, want)
      elseif kind == "member_expression" then
        local object, property = field(node, "object"), text(field(node, "property"), src)
        if object:type() == "this" then
          return file .. "@this." .. property, ""
        end
        -- `rutas.usuarios` de un módulo importado, o `new Rutas().router`
        local class = object:type() == "new_expression" and field(object, "constructor") or object
        local name = text(class, src)
        local value = mod.values[name]
        if value and value:type() == "new_expression" then
          name = text(field(value, "constructor"), src)
        end
        local import = mod.imports[name]
        if import then
          local other, label = exported(import.source, property, file, 0)
          if other then
            return other .. "@" .. label, ""
          end
          other = exported(import.source, import.name, file, 0)
          return other and (other .. "@this." .. property) or nil, ""
        end
        return nil
      elseif kind ~= "call_expression" and kind ~= "new_expression" then
        return nil
      end

      local source = required(node, src)
      if source then
        local other, label = exported(source, "*", file, 0)
        return other and (other .. "@" .. label) or nil, ""
      end

      local found = constructor(node)
      if found then
        versions = versions + 1
        local key = want or (file .. "#" .. versions)
        info[key] = found
        return key, ""
      end
      local fn = field(node, "function")
      if not fn then
        return nil
      end
      local args = children(field(node, "arguments"))

      if fn:type() ~= "member_expression" then
        local import = fn:type() == "identifier" and mod.imports[text(fn, src)]
        if import and import.source == "fastify-plugin" and args[1] then
          if want and FUNCTIONS[args[1]:type()] then
            enter(args[1], env, want)
            return want, ""
          end
          return plugin(args[1], env), ""
        end
        -- `registrar(app)`: el router pasa como argumento.
        local target = eval(fn, env)
        if target then
          for i, arg in ipairs(args) do
            local key, prefix = nil, nil
            if arg:type() == "identifier" or arg:type() == "member_expression" then
              key, prefix = eval(arg, env)
            end
            if key then
              graph:edge(key, target .. ":" .. i, prefix)
            end
          end
          return target .. ":return", ""
        end
        return nil
      end

      local owner, base, what = eval(field(fn, "object"), env, want)
      local property = field(fn, "property")
      local name = text(property, src)
      if not owner then
        return nil
      end

      if name == "register" and args[1] then
        local value = property_of(args[2], "prefix")
          or property_of(property_of(args[2], "options") or args[2], "prefix")
        local prefix = util.join(base, value and string(value, true) or "")
        local import = args[1]:type() == "identifier" and mod.imports[text(args[1], src)]
        if import and import.source == "@fastify/autoload" then
          autoload(owner, args[2], prefix)
        else
          local child = plugin(args[1], env)
          if child then
            graph:edge(owner, child .. ":1", prefix)
          end
        end
      elseif name == "route" and #args == 1 and args[1]:type() == "object" then
        -- fastify.route({ method: ["GET"], url: "/x", handler })
        local method, url = property_of(args[1], "method"), property_of(args[1], "url")
        for _, verb in ipairs(method and url and paths(method) or {}) do
          add(
            owner,
            METHODS[verb:lower()] or verb,
            util.join(base, string(url, true)),
            property_of(args[1], "handler"),
            url
          )
        end
      elseif METHODS[name] then
        if what == "route" then
          add(owner, METHODS[name], base, args[#args], property)
        elseif #args >= 2 then
          for _, path in ipairs(paths(args[1])) do
            add(owner, METHODS[name], util.join(base, path), args[#args], args[1])
          end
        end
      elseif name == "on" and #args >= 3 then
        for _, method in ipairs(paths(args[1])) do
          for _, path in ipairs(paths(args[2])) do
            add(owner, method:upper(), util.join(base, path), args[#args], args[2])
          end
        end
      elseif name == "openapi" and args[1] then
        -- @hono/zod-openapi: app.openapi(createRoute({ method, path }), handler)
        local spec, spec_src = args[1], src
        if spec:type() == "identifier" then
          local label = text(spec, src)
          local import = mod.imports[label]
          spec = mod.values[label]
          if import then
            local other, inner = exported(import.source, import.name, file, 0)
            spec, spec_src = other and mods[other].values[inner], other and mods[other].src
          end
        end
        local object = spec and spec:type() == "call_expression" and children(field(spec, "arguments"))[1]
        local method, path
        for _, pair in ipairs(object and children(object) or {}) do
          if pair:type() == "pair" then
            local key = text(field(pair, "key"), spec_src)
            if key == "method" then
              method = js.string(field(pair, "value"), spec_src)
            elseif key == "path" then
              path = js.string(field(pair, "value"), spec_src)
            end
          end
        end
        if method and path then
          add(owner, method:upper(), util.join(base, path), args[2], args[1])
        end
      elseif name == "route" and #args == 1 then
        return owner, util.join(base, string(args[1], true)), "route"
      elseif name == "route" and #args == 2 then
        mount(owner, util.join(base, string(args[1], true)), args, env, 2)
      elseif name == "use" and args[1] then
        local path = args[1]:type() ~= "call_expression" and string(args[1])
        mount(owner, util.join(base, path or ""), args, env, path and 2 or 1)
      elseif name == "basePath" and args[1] then
        versions = versions + 1
        local key = file .. "#" .. versions
        graph:edge(owner, key, util.join(base, string(args[1], true)))
        info[key] = info[owner]
        return key, ""
      end
      return owner, base, what
    end

    --- Entra en una función con sus parámetros como routers posibles.
    function enter(node, env, id)
      local inner = setmetatable({}, { __index = env })
      local params = field(node, "parameters")
      for i, param in ipairs(params and children(params) or {}) do
        local name = field(param, "pattern") or param
        if name:type() == "identifier" then
          inner[text(name, src)] = id and (id .. ":" .. i) or false
        end
      end
      local body = field(node, "body")
      if body then
        visit(body, inner, id)
        if body:type() ~= "statement_block" and id then
          local key, prefix = eval(body, inner)
          if key then
            graph:edge(id .. ":return", key, prefix)
          end
        end
      end
    end

    function visit(node, env, fn_id)
      for _, child in ipairs(children(node)) do
        local kind = child:type()
        if kind == "variable_declarator" then
          local name, value = field(child, "name"), field(child, "value")
          if value and name:type() == "identifier" then
            local label = text(name, src)
            local top = env.__top and rawget(env, "__top")
            local want = file .. "@" .. label .. (top and "" or ("#" .. child:start()))
            if FUNCTIONS[value:type()] then
              enter(value, env, want)
              env[label] = want
            else
              -- `basePath` crea otro router: el nombre es para ese, no para el primero.
              local direct = not text(value, src):find("%.basePath%(") and want or nil
              local key, prefix = eval(value, env, direct)
              if key and key ~= want then
                if prefix == "" then
                  graph:alias(want, key)
                else
                  graph:edge(key, want, prefix)
                end
              end
              env[label] = key and want or (not top and false or nil)
              if not key then
                visit(value, env, fn_id)
              end
            end
          end
        elseif kind == "assignment_expression" then
          local left, right = field(child, "left"), field(child, "right")
          if FUNCTIONS[right:type()] then
            -- Los exports en línea se recorren aparte.
            if not text(left, src):match("exports") then
              enter(right, env)
            end
          else
            local target = left:type() == "member_expression"
                and field(left, "object"):type() == "this"
                and (file .. "@" .. text(left, src))
              or nil
            local key = eval(right, env, target)
            if target and key and key ~= target then
              graph:alias(target, key)
            elseif left:type() == "identifier" and key then
              env[text(left, src)] = key
            end
          end
        elseif kind == "public_field_definition" or kind == "field_definition" then
          local name, value = field(child, "name") or field(child, "property"), field(child, "value")
          if name and value then
            if FUNCTIONS[value:type()] then
              enter(value, env)
            else
              local target = file .. "@this." .. text(name, src)
              local key = eval(value, env, target)
              if key and key ~= target then
                graph:alias(target, key)
              end
            end
          end
        elseif FUNCTIONS[kind] then
          local name = field(child, "name")
          local id = name and kind == "function_declaration" and (file .. "@" .. text(name, src)) or nil
          enter(child, env, id)
        elseif kind == "return_statement" then
          local value = children(child)[1]
          local key, prefix = nil, nil
          if value then
            key, prefix = eval(value, env)
          end
          if key and fn_id then
            graph:edge(fn_id .. ":return", key, prefix)
          elseif not key then
            visit(child, env, fn_id)
          end
        elseif kind == "call_expression" then
          eval(child, env)
          -- Los argumentos pueden contener callbacks con más rutas.
          local args = field(child, "arguments")
          if args then
            for _, arg in ipairs(children(args)) do
              if FUNCTIONS[arg:type()] then
                enter(arg, env)
              end
            end
          end
        else
          visit(child, env, fn_id)
        end
      end
    end

    -- Las funciones de módulo se conocen antes de recorrerlas.
    for _, node in ipairs(children(mod.tree)) do
      local fn = node:type() == "export_statement" and field(node, "declaration") or node
      if fn:type() == "function_declaration" and field(fn, "name") then
        mod.functions[text(field(fn, "name"), src)] = true
      end
    end
    local env = { __top = true }
    visit(mod.tree, env)
    for _, item in pairs(mod.exports) do
      if item.node then
        local id = file .. "@" .. item.name
        if FUNCTIONS[item.node:type()] then
          enter(item.node, env, id)
        else
          local key, prefix = eval(item.node, env, id)
          if key and key ~= id then
            graph:edge(id, key, prefix)
          end
        end
      end
    end
  end

  -- Solo cuentan las rutas que cuelgan de algo que es un router de verdad.
  local known = {}
  for key, item in pairs(info) do
    known[graph:find(key)] = item
  end
  local up, down = {}, {}
  for child, list in pairs(graph.parents) do
    child = graph:find(child)
    for _, parent in ipairs(list) do
      local key = graph:find(parent.key)
      up[child] = up[child] or {}
      table.insert(up[child], key)
      down[key] = down[key] or {}
      table.insert(down[key], child)
    end
  end
  local function related(key, links, seen)
    if known[key] then
      return known[key]
    end
    seen[key] = true
    for _, other in ipairs(links[key] or {}) do
      local found = not seen[other] and related(other, links, seen)
      if found then
        return found
      end
    end
  end
  graph.routes = vim.tbl_filter(function(route)
    local key = graph:find(route.node)
    local item = related(key, up, {}) or related(key, down, {})
    if not item then
      -- `export default (app) => {...}` que nadie llama a la vista.
      local owner = key:match("^(.*):%d+$")
      local file = owner and owner:match("^(.-)@")
      for _, framework in ipairs({ "express", "fastify" }) do
        if file and mods[file] and mods[file].src:find("['\"]" .. framework .. "['\"]") then
          item = { framework = framework }
        end
      end
    end
    route.framework = item and item.framework
    return item ~= nil
  end, graph.routes)

  return graph:resolve({
    framework = M.name,
    is_partial = function(key)
      local item = known[key]
      return item == nil or item.partial == true
    end,
  })
end

return M
