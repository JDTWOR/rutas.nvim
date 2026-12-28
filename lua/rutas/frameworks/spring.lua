--- Spring MVC y WebFlux con anotaciones.
local util = require("rutas.util")

local M = {
  name = "spring",
  lang = "java",
  globs = { "*.java" },
  marker = [[@(Get|Post|Put|Delete|Patch|Request)Mapping]],
  pattern = [[@(Get|Post|Put|Delete|Patch|Request)Mapping|static\s+final\s+String|final\s+static\s+String]],
}

local METHODS = {
  GetMapping = "GET",
  PostMapping = "POST",
  PutMapping = "PUT",
  DeleteMapping = "DELETE",
  PatchMapping = "PATCH",
  RequestMapping = "ANY",
}

local text, field, children = util.text, util.field, util.children

--- Texto de una expresión: literal, constante o suma de ambas.
local function string(node, src, constants)
  local kind = node:type()
  if kind == "string_literal" then
    return (text(node, src):gsub('^"', ""):gsub('"$', ""))
  elseif kind == "identifier" or kind == "field_access" then
    local value = constants[text(node, src):match("[%w_]+$")]
    if value then
      return value
    end
  elseif kind == "binary_expression" then
    return string(field(node, "left"), src, constants) .. string(field(node, "right"), src, constants)
  elseif kind == "parenthesized_expression" then
    return string(children(node)[1], src, constants)
  end
  return util.unknown(text(node, src))
end

--- Rutas de un valor: un texto o `{ "/a", "/b" }`.
local function values(node, src, constants)
  if node:type() ~= "element_value_array_initializer" then
    return { string(node, src, constants) }
  end
  return vim.tbl_map(function(child)
    return string(child, src, constants)
  end, children(node))
end

--- Prefijo de application.properties o application.yml: context-path y similares.
local SETTINGS = { "server.servlet.context-path", "spring.webflux.base-path", "spring.mvc.servlet.path" }

local function context_path(file, cache)
  local base = file:match("^(.*)/src/main/")
  if not base then
    return ""
  elseif cache[base] then
    return cache[base]
  end
  local found = {}
  local dir = base .. "/src/main/resources/application"
  for line in (util.read(dir .. ".properties") or ""):gmatch("[^\n]+") do
    local key, value = line:match("^%s*([%w%.%-]+)%s*[=:]%s*(.-)%s*$")
    if key then
      found[key] = value
    end
  end
  local stack = {}
  for line in (util.read(dir .. ".yml") or util.read(dir .. ".yaml") or ""):gmatch("[^\n]+") do
    if line:match("^%-%-%-") and next(found) then
      break -- los documentos siguientes son de otros perfiles
    end
    local indent, key, value = line:match("^(%s*)([%w%.%-]+):%s*(.-)%s*$")
    if key then
      while stack[1] and stack[#stack].indent >= #indent do
        stack[#stack] = nil
      end
      stack[#stack + 1] = { indent = #indent, key = key }
      if value ~= "" then
        local path = vim.tbl_map(function(item)
          return item.key
        end, stack)
        found[table.concat(path, ".")] = value:gsub("%s+#.*$", ""):gsub("^[\"']", ""):gsub("[\"']$", "")
      end
    end
  end
  local prefix = ""
  for _, key in ipairs(SETTINGS) do
    local value = found[key]
    if value and value ~= "/" and value ~= "" then
      -- ${VAR:/api} tiene un valor por defecto; ${VAR} no.
      value = value:match("^%${[^:}]+:(.*)}$") or (value:find("${", 1, true) and util.unknown(value)) or value
      prefix = util.join(prefix, value)
    end
  end
  cache[base] = prefix:gsub("/+$", "")
  return cache[base]
end

--- Anotaciones de una clase o método: { nombre = { paths, methods, node } }
local function annotations(node, src, constants)
  local out = {}
  for _, child in ipairs(children(node)) do
    if child:type() == "modifiers" then
      for _, item in ipairs(children(child)) do
        if item:type() == "annotation" or item:type() == "marker_annotation" then
          local name = text(field(item, "name"), src):match("[%w_]+$")
          local info = { paths = {}, methods = {}, node = item }
          for _, arg in ipairs(children(field(item, "arguments"))) do
            if arg:type() ~= "element_value_pair" then
              vim.list_extend(info.paths, values(arg, src, constants))
            else
              local key = text(field(arg, "key"), src)
              if key == "value" or key == "path" then
                vim.list_extend(info.paths, values(field(arg, "value"), src, constants))
              elseif key == "method" then
                for word in text(field(arg, "value"), src):gmatch("%f[%w]%u+%f[%W]") do
                  info.methods[#info.methods + 1] = word
                end
              end
            end
          end
          if #info.paths == 0 then
            info.paths = { "" }
          end
          out[name] = info
        end
      end
    end
  end
  return out
end

function M.scan(files, _, tick)
  local routes, constants, contexts = {}, {}, {}

  -- Constantes por nombre; si el mismo nombre tiene dos valores, no se usa.
  for _, file in ipairs(files) do
    for name, value in (util.read(file) or ""):gmatch('String%s+([%w_]+)%s*=%s*"([^"\n]*)"%s*;') do
      if constants[name] == nil then
        constants[name] = value
      elseif constants[name] ~= value then
        constants[name] = false
      end
    end
  end

  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)
    if src and not src:find("Mapping") then
      src = nil
    end

    local function walk(node, prefixes)
      for _, child in ipairs(children(node)) do
        local kind = child:type()
        if kind == "class_declaration" or kind == "interface_declaration" or kind == "record_declaration" then
          local found = annotations(child, src, constants)
          -- @FeignClient describe llamadas a otro servicio, no rutas propias.
          if not found.FeignClient and field(child, "body") then
            local own = found.RequestMapping and found.RequestMapping.paths or { "" }
            walk(field(child, "body"), own)
          end
        elseif kind == "method_declaration" then
          for name, info in pairs(annotations(child, src, constants)) do
            if METHODS[name] then
              local line, col = util.pos(info.node)
              local methods = #info.methods > 0 and info.methods or { METHODS[name] }
              for _, prefix in ipairs(prefixes) do
                for _, path in ipairs(info.paths) do
                  for _, method in ipairs(methods) do
                    local full = util.join(util.join(context_path(file, contexts), prefix), path)
                    full = full == "" and "/" or full
                    routes[#routes + 1] = {
                      method = method,
                      path = full,
                      handler = text(field(child, "name"), src),
                      file = file,
                      line = line,
                      col = col,
                      framework = M.name,
                      partial = full:find("‹", 1, true) ~= nil,
                    }
                  end
                end
              end
            end
          end
        end
      end
    end

    if src then
      walk(util.parse(src, "java"), { "" })
    end
  end
  return routes
end

return M
