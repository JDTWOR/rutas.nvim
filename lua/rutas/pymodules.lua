--- Encuentra a qué archivo apunta un import de Python.
local util = require("rutas.util")

local M = {}

local text, field, children = util.text, util.field, util.children

---@param files string[]
---@return fun(module: string, from: string): string?
function M.index(files, root)
  local by_suffix = {}
  for _, file in ipairs(files) do
    local rel = file:sub(#root + 2):gsub("%.py$", ""):gsub("/__init__$", "")
    local segs = vim.split(rel, "/", { plain = true })
    for i = 1, #segs do
      local suffix = table.concat(segs, ".", i)
      by_suffix[suffix] = by_suffix[suffix] or {}
      table.insert(by_suffix[suffix], file)
    end
  end

  return function(module, from)
    local dots, rest = module:match("^(%.*)(.*)$")
    if #dots > 0 then
      local dir = vim.fs.dirname(from)
      for _ = 2, #dots do
        dir = vim.fs.dirname(dir)
      end
      local base = dir .. (rest ~= "" and "/" .. rest:gsub("%.", "/") or "")
      for _, file in ipairs(files) do
        if file == base .. ".py" or file == base .. "/__init__.py" then
          return file
        end
      end
      return nil
    end
    -- Con varios candidatos gana el que comparte más ruta con quien importa.
    local best, score, tie
    for _, file in ipairs(by_suffix[module] or {}) do
      local n = 0
      while n < #file and file:byte(n + 1) == from:byte(n + 1) do
        n = n + 1
      end
      if not score or n > score then
        best, score, tie = file, n, false
      elseif n == score then
        tie = true
      end
    end
    return not tie and best or nil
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

--- Contenido de un string sin comillas, o nil si no es un literal simple.
function M.string(node, src)
  if node and node:type() == "string" then
    local out = {}
    for _, part in ipairs(children(node)) do
      if part:type() == "string_content" then
        out[#out + 1] = text(part, src)
      elseif part:type() == "interpolation" then
        out[#out + 1] = util.unknown(text(part, src))
      end
    end
    return table.concat(out)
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
