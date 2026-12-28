--- Lo común a los frameworks de Node: lenguaje de cada archivo, imports y exports.
local util = require("rutas.util")

local M = {}

M.langs = { "javascript", "typescript", "tsx" }
M.globs = { "*.js", "*.mjs", "*.cjs", "*.jsx", "*.ts", "*.mts", "*.cts", "*.tsx" }

local text, field, children = util.text, util.field, util.children

function M.lang(file)
  if file:match("%.tsx$") then
    return "tsx"
  end
  return file:match("%.[mc]?ts$") and "typescript" or "javascript"
end

--- Texto de un string o plantilla; las partes `${...}` quedan como desconocidas.
function M.string(node, src)
  local kind = node and node:type()
  if kind == "string" then
    return (text(node, src):sub(2, -2))
  elseif kind == "template_string" then
    local out = {}
    for _, part in ipairs(children(node)) do
      out[#out + 1] = part:type() == "template_substitution" and util.unknown(text(part, src)) or text(part, src)
    end
    return table.concat(out)
  end
end

local EXTENSIONS =
  { "", ".ts", ".tsx", ".js", ".mjs", ".jsx", ".cjs", ".mts", "/index.ts", "/index.tsx", "/index.js", "/index.mjs" }

local function existing(base, known)
  for _, ext in ipairs(EXTENSIONS) do
    if known[base .. ext] then
      return base .. ext
    end
  end
  -- TypeScript con ESM importa "./x.js" aunque el archivo sea x.ts
  local stem = base:match("^(.*)%.[mc]?jsx?$")
  return stem and existing(stem, known) or nil
end

--- Archivo al que apunta un import relativo o con alias (`@/x`, `src/x`).
---@param known table<string, any> archivos analizados
function M.find(source, from, root, known)
  if source:sub(1, 1) == "." then
    return existing(vim.fs.normalize(vim.fs.dirname(from) .. "/" .. source), known)
  end
  local rest = source:match("^[@~#]/(.*)$") or source
  local dir = vim.fs.dirname(from)
  while #dir >= #root do
    local found = existing(dir .. "/" .. rest, known) or existing(dir .. "/src/" .. rest, known)
    if found then
      return found
    end
    dir = vim.fs.dirname(dir)
  end
end

return M
