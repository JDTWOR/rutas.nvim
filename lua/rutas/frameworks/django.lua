--- Django: `urlpatterns` con path/re_path/include y Django REST Framework.
--- Los métodos salen de la vista: clases genéricas, `def get`, @api_view y ViewSets.
local Graph = require("rutas.graph")
local py = require("rutas.pymodules")
local util = require("rutas.util")

local M = {
  name = "django",
  lang = "python",
  globs = { "*.py" },
  marker = [[\burlpatterns\b]],
  pattern = [[\burlpatterns\b|class \w+\(.*(View|Mixin|ViewSet)|api_view|require_(GET|POST|safe|http_methods)|\.register\(]],
}

local text, field, children = util.text, util.field, util.children

local HTTP = { "get", "post", "put", "patch", "delete", "head", "options" }

--- Métodos de las clases base que trae cada librería.
local BASES = {
  ListAPIView = { "GET" },
  CreateAPIView = { "POST" },
  RetrieveAPIView = { "GET" },
  DestroyAPIView = { "DELETE" },
  UpdateAPIView = { "PUT", "PATCH" },
  ListCreateAPIView = { "GET", "POST" },
  RetrieveUpdateAPIView = { "GET", "PUT", "PATCH" },
  RetrieveDestroyAPIView = { "GET", "DELETE" },
  RetrieveUpdateDestroyAPIView = { "GET", "PUT", "PATCH", "DELETE" },
  TemplateView = { "GET" },
  ListView = { "GET" },
  DetailView = { "GET" },
  FormView = { "GET", "POST" },
  CreateView = { "GET", "POST" },
  UpdateView = { "GET", "POST" },
  DeleteView = { "GET", "POST" },
  LoginView = { "GET", "POST" },
}

--- Acciones de un ViewSet: método y si va sobre un elemento.
local ACTIONS = {
  { "list", "GET", false },
  { "create", "POST", false },
  { "retrieve", "GET", true },
  { "update", "PUT", true },
  { "partial_update", "PATCH", true },
  { "destroy", "DELETE", true },
}

local VIEWSETS = {
  ModelViewSet = { "list", "create", "retrieve", "update", "partial_update", "destroy" },
  ReadOnlyModelViewSet = { "list", "retrieve" },
  ListModelMixin = { "list" },
  CreateModelMixin = { "create" },
  RetrieveModelMixin = { "retrieve" },
  UpdateModelMixin = { "update", "partial_update" },
  DestroyModelMixin = { "destroy" },
}

--- `["get", "post"]` -> { "GET", "POST" }
local function words(str)
  local out = {}
  for word in (str or ""):gmatch("[\"'](%a+)[\"']") do
    out[#out + 1] = word:upper()
  end
  return out
end

function M.scan(files, root, tick)
  local graph = Graph.new()
  local units, classes, functions = {}, {}, {}

  -- ─── Primera pasada: vistas ─────────────────────────────
  local function read_class(node, file, src, decorators)
    local class =
      { name = text(field(node, "name"), src), file = file, bases = {}, methods = {}, defs = {}, extra = {} }
    for _, base in ipairs(children(field(node, "superclasses"))) do
      class.bases[#class.bases + 1] = text(base, src):match("[%w_]+$")
    end
    for _, item in ipairs(children(field(node, "body"))) do
      local def, decos = item, {}
      if item:type() == "decorated_definition" then
        def = field(item, "definition")
        for _, child in ipairs(children(item)) do
          if child:type() == "decorator" then
            decos[#decos + 1] = child
          end
        end
      end
      if def:type() == "function_definition" then
        local name = text(field(def, "name"), src)
        class.defs[name] = true
        if vim.tbl_contains(HTTP, name) then
          class.methods[#class.methods + 1] = name:upper()
        end
        for _, deco in ipairs(decos) do
          local call = children(deco)[1]
          if call:type() == "call" and text(field(call, "function"), src):match("[%w_]+$") == "action" then
            local _, named = py.args(call)
            local list = named("methods", src)
            local line, col = util.pos(def)
            local methods = words(list and text(list, src))
            table.insert(class.extra, {
              name = name,
              methods = #methods > 0 and methods or { "GET" },
              detail = named("detail", src) ~= nil and text(named("detail", src), src) == "True",
              path = py.string(named("url_path", src), src) or name,
              file = file,
              line = line,
              col = col,
            })
          end
        end
      else
        local name, value = text(item, src):match("^([%w_]+)%s*=%s*(.*)$")
        if name == "http_method_names" then
          class.only = words(value)
        elseif name == "lookup_field" or name == "lookup_url_kwarg" then
          class[name] = value:match("[\"']([%w_]+)[\"']")
        end
      end
    end
    class.decorators = decorators
    classes[class.name] = classes[class.name] or {}
    table.insert(classes[class.name], class)
  end

  for _, file in ipairs(files) do
    tick()
    local src = util.read(file) or ""
    local tree = util.parse(src, "python")
    units[#units + 1] = { file = file, src = src, tree = tree }
    for _, node in ipairs(children(tree)) do
      if node:type() == "class_definition" then
        read_class(node, file, src)
      elseif node:type() == "decorated_definition" then
        local def = field(node, "definition")
        if def:type() == "class_definition" then
          read_class(def, file, src)
        else
          local methods
          for _, deco in ipairs(children(node)) do
            local line = deco:type() == "decorator" and text(deco, src) or ""
            local name = line:match("^@[%w_%.]-([%w_]+)%f[^%w_]") or ""
            if name == "api_view" or name == "require_http_methods" then
              methods = words(line)
              methods = #methods > 0 and methods or { "GET" }
            elseif name == "require_GET" or name == "require_safe" then
              methods = { "GET" }
            elseif name == "require_POST" then
              methods = { "POST" }
            end
          end
          if methods then
            local name = text(field(def, "name"), src)
            functions[name] = functions[name] or {}
            table.insert(functions[name], { file = file, methods = methods })
          end
        end
      end
    end
  end

  --- Con nombres repetidos en varias apps gana el archivo más cercano.
  local function closest(list, file)
    local best, score, tie
    for _, item in ipairs(list or {}) do
      local n = 0
      while n < #file and item.file:byte(n + 1) == file:byte(n + 1) do
        n = n + 1
      end
      if not score or n > score then
        best, score, tie = item, n, false
      elseif n == score then
        tie = true
      end
    end
    return not tie and best or nil
  end

  --- Recorre una clase y sus bases del proyecto; `fn(nombre, clase?)`.
  local function lineage(name, file, fn, depth)
    depth = depth or 0
    if depth > 8 then
      return
    end
    local class = closest(classes[name], file)
    fn(name, class)
    for _, base in ipairs(class and class.bases or {}) do
      lineage(base, class.file, fn, depth + 1)
    end
  end

  local function view_methods(name, file)
    local set, only = {}, nil
    lineage(name, file, function(base, class)
      for _, method in ipairs(class and class.methods or BASES[base] or {}) do
        set[method] = true
      end
      only = only or (class and class.only)
    end)
    local out = {}
    for _, method in ipairs(HTTP) do
      method = method:upper()
      if set[method] and (not only or vim.tbl_contains(only, method)) then
        out[#out + 1] = method
      end
    end
    return #out > 0 and out or { "ANY" }
  end

  -- ─── Segunda pasada: urlpatterns ────────────────────────
  for _, unit in ipairs(units) do
    tick()
    local file, src = unit.file, unit.src
    local routers = {}
    local visit

    local function add(key, method, path, handler, at)
      local line, col = util.pos(at)
      graph:route(key, { method = method, path = path, handler = handler, file = file, line = line, col = col })
    end

    --- Vista de `path(...)`: etiqueta y métodos.
    local function view_of(node)
      local code = text(node, src)
      local name, args = code:match("([%w_]+)%.as_view%((.*)%)")
      if not name then
        local fn = closest(functions[code:match("([%w_]+)$") or ""], file)
        return util.short(code), fn and fn.methods or { "ANY" }
      end
      -- ViewSet.as_view({"get": "list"})
      local actions = {}
      for method in args:gmatch("[\"'](%a+)[\"']%s*:") do
        actions[#actions + 1] = method:upper()
      end
      return name, args:match("^%s*{") and #actions > 0 and actions or view_methods(name, file)
    end

    --- router.register("users", UserViewSet)
    local function register(call, key, slash)
      local pos, named = py.args(call)
      local first, view = pos[1] or named("prefix", src), pos[2] or named("viewset", src)
      local prefix = first and view and py.string(first, src)
      if not prefix then
        return false
      end
      local name = text(view, src):match("[%w_]+$")
      local found, extra, only, lookup, known = {}, {}, nil, nil, false
      lineage(name, file, function(base, class)
        known = known or class ~= nil
        for _, action in ipairs(VIEWSETS[base] or {}) do
          found[action] = true
        end
        for action in pairs(class and class.defs or {}) do
          found[action] = true
        end
        for _, item in ipairs(class and class.extra or {}) do
          extra[#extra + 1] = item
        end
        only = only or (class and class.only)
        lookup = lookup or (class and (class.lookup_url_kwarg or class.lookup_field))
      end)
      local base = prefix == "" and "" or prefix .. slash
      if not known then
        add(key, "ANY", base, name, call)
        return true
      end
      local item = (prefix == "" and "" or prefix .. "/") .. "<" .. (lookup or "pk") .. ">"
      for _, action in ipairs(ACTIONS) do
        if found[action[1]] and (not only or vim.tbl_contains(only, action[2])) then
          add(key, action[2], action[3] and item .. slash or base, name .. "." .. action[1], call)
        end
      end
      for _, action in ipairs(extra) do
        for _, method in ipairs(action.methods) do
          graph:route(key, {
            method = method,
            path = (action.detail and item .. "/" or (prefix == "" and "" or prefix .. "/")) .. action.path .. slash,
            handler = name .. "." .. action.name,
            file = action.file,
            line = action.line,
            col = action.col,
          })
        end
      end
      return true
    end

    local function include(node, path)
      local target = py.args(node)[1]
      if target and target:type() == "tuple" then
        target = children(target)[1]
      end
      local module = target and py.string(target, src)
      if module then
        local other = py.find(module, file, root)
        if other and other.file then
          graph:edge(file, other.file, path)
        end
      elseif target and target:type() == "list" then
        visit(target, path)
      elseif target then
        local router = text(target, src):match("^([%w_%.]+)%.urls$")
        if router then
          graph:edge(file, file .. "#" .. router, path)
        end
      end
    end

    local function pattern(call, name, prefix)
      local pos, named = py.args(call)
      local first = pos[1] or named("route", src) or named("regex", src)
      local view = pos[2] or named("view", src)
      if not (first and view) then
        return
      end
      local path = py.string(first, src) or util.unknown(text(first, src))
      if name ~= "path" then
        path = path:gsub("^%^", ""):gsub("%$$", "")
      end
      path = util.join(prefix, path)
      if view:type() == "call" and text(field(view, "function"), src):match("[%w_]+$") == "include" then
        return include(view, path)
      end
      local label, methods = view_of(view)
      for _, method in ipairs(methods) do
        add(file, method, path, label, call)
      end
    end

    function visit(node, prefix)
      for _, child in ipairs(children(node)) do
        local handled = false
        if child:type() == "assignment" then
          local code = text(child, src)
          local router = code:match("^([%w_]+)%s*=%s*[%w_%.]*Router%(")
          if router then
            routers[router] = code:find("trailing_slash%s*=%s*False") and "" or "/"
          end
        elseif child:type() == "call" then
          local fn = field(child, "function")
          local name = text(fn, src)
          if name == "path" or name == "re_path" or name == "url" then
            pattern(child, name, prefix)
            handled = true
          elseif fn:type() == "attribute" and routers[name:match("^(.*)%.register$") or ""] then
            local router = name:match("^(.*)%.register$")
            handled = register(child, file .. "#" .. router, routers[router])
          end
        elseif child:type() == "attribute" and routers[text(child, src):match("^([%w_]+)%.urls$") or ""] then
          -- urlpatterns = router.urls
          graph:edge(file, file .. "#" .. text(field(child, "object"), src), prefix)
        end
        if not handled then
          visit(child, prefix)
        end
      end
    end

    if src:find("urlpatterns") or src:find("Router%(") then
      visit(unit.tree, "")
    end
  end

  return graph:resolve({
    framework = M.name,
    -- El urls.py principal vive junto a settings o wsgi; el resto debería estar incluido.
    is_partial = function(key)
      local dir = vim.fs.dirname((key:gsub("#.*$", "")))
      for _, name in ipairs({ "settings.py", "settings", "wsgi.py", "asgi.py" }) do
        if vim.uv.fs_stat(dir .. "/" .. name) then
          return false
        end
      end
      return true
    end,
  })
end

return M
