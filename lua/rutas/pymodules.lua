--- Resuelve imports, constantes y textos de Python.
local util = require("rutas.util")

local M = {}

local text, field, children = util.text, util.field, util.children

local function is_dir(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == "directory"
end

local function is_file(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == "file"
end

--- Archivo o paquete de una ruta sin extensión.
---@return { file?: string, dir?: string }?
local function at(base)
  if is_file(base .. "/__init__.py") then
    return { file = base .. "/__init__.py", dir = base }
  elseif is_file(base .. ".py") then
    return { file = base .. ".py" }
  elseif is_dir(base) then
    return { dir = base }
  end
end

--- Busca un módulo como lo haría Python desde `from`, sin salir de `root`.
---@return { file?: string, dir?: string }?
function M.find(module, from, root)
  local dots, rest = module:match("^(%.*)(.*)$")
  local path = rest:gsub("%.", "/")
  local dir = vim.fs.dirname(from)
  if #dots > 0 then
    for _ = 2, #dots do
      dir = vim.fs.dirname(dir)
    end
    return at(path == "" and dir or dir .. "/" .. path)
  end
  while #dir >= #root do
    local found = at(dir .. "/" .. path) or at(dir .. "/src/" .. path)
    if found and (found.file or found.dir ~= root) then
      return found
    end
    dir = vim.fs.dirname(dir)
  end
end

--- Imports de un archivo: { alias = { module, name? } }
function M.imports(tree, src)
  local out = {}
  local function walk(node)
    for _, child in ipairs(children(node)) do
      local kind = child:type()
      if kind == "import_from_statement" then
        local module = text(field(child, "module_name"), src)
        for _, item in ipairs(child:field("name")) do
          local name, alias = item, item
          if item:type() == "aliased_import" then
            name, alias = field(item, "name"), field(item, "alias")
          end
          out[text(alias, src)] = { module = module, name = text(name, src) }
        end
      elseif kind == "import_statement" then
        for _, item in ipairs(child:field("name")) do
          if item:type() == "aliased_import" then
            out[text(field(item, "alias"), src)] = { module = text(field(item, "name"), src) }
          else
            out[text(item, src)] = { module = text(item, src) }
          end
        end
      elseif not kind:find("expression") then
        walk(child)
      end
    end
  end
  walk(tree)
  return out
end

--- Textos con pinta de prefijo (`API_V1_STR = "/api/v1"`) de todos los archivos.
--- Un nombre con valores distintos no sirve: no se sabe cuál toca.
function M.constants(units)
  local all = {}
  for _, unit in ipairs(units) do
    for line in unit.src:gmatch("[^\n]+") do
      local name, value = line:match("^%s*([%w_]+)%s*=%s*[\"'](/?[%w_/{}%.%-]*)[\"']")
      if not name then
        name, value = line:match("^%s*([%w_]+)%s*:%s*[%w_%.%[%]]+%s*=%s*[\"'](/?[%w_/{}%.%-]*)[\"']")
      end
      if name and (value == "" or value:sub(1, 1) == "/") then
        if all[name] == nil then
          all[name] = value
        elseif all[name] ~= value then
          all[name] = false
        end
      end
    end
  end
  return all
end

--- Valor de un texto. Con `constants`, también nombres, f-strings y sumas.
---@return string?
function M.string(node, src, constants)
  if not node then
    return nil
  end
  local kind = node:type()
  if kind == "string" then
    local out = {}
    for _, part in ipairs(children(node)) do
      if part:type() == "string_content" then
        out[#out + 1] = text(part, src)
      elseif part:type() == "interpolation" then
        local inner = children(part)[1]
        out[#out + 1] = M.string(inner, src, constants) or util.unknown(text(inner or part, src))
      end
    end
    return table.concat(out)
  elseif kind == "concatenated_string" then
    local out = {}
    for _, part in ipairs(children(node)) do
      out[#out + 1] = M.string(part, src, constants) or ""
    end
    return table.concat(out)
  elseif not constants then
    return nil
  elseif kind == "identifier" or kind == "attribute" then
    return constants[text(node, src):match("[%w_]+$")] or nil
  elseif kind == "binary_operator" then
    local left, right = field(node, "left"), field(node, "right")
    local a, b = M.string(left, src, constants), M.string(right, src, constants)
    return (a or b) and (a or util.unknown(text(left, src))) .. (b or util.unknown(text(right, src))) or nil
  end
end

--- Separa los argumentos de una llamada en posicionales y con nombre.
function M.args(call)
  local pos, named = {}, {}
  for _, arg in ipairs(children(field(call, "arguments"))) do
    if arg:type() == "keyword_argument" then
      named[#named + 1] = arg
    else
      pos[#pos + 1] = arg
    end
  end
  return pos,
    function(name, src)
      for _, arg in ipairs(named) do
        if text(field(arg, "name"), src) == name then
          return field(arg, "value")
        end
      end
    end
end

return M
