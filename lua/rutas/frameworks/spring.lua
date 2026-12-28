--- Spring MVC y WebFlux con anotaciones.
local util = require("rutas.util")

local M = {
  name = "spring",
  lang = "java",
  globs = { "*.java" },
  pattern = [[@(Get|Post|Put|Delete|Patch|Request)Mapping]],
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

--- Rutas de un valor: literal, `{ "/a", "/b" }` o una constante que no conocemos.
local function values(node, src)
  if node:type() == "string_literal" then
    return { (text(node, src):gsub('^"', ""):gsub('"$', "")) }
  elseif node:type() == "element_value_array_initializer" then
    local out = {}
    for _, child in ipairs(children(node)) do
      vim.list_extend(out, values(child, src))
    end
    return out
  end
  return { util.unknown(text(node, src)) }
end

--- Anotaciones de una clase o método: { nombre = { paths, methods, node } }
local function annotations(node, src)
  local out = {}
  for _, child in ipairs(children(node)) do
    if child:type() == "modifiers" then
      for _, item in ipairs(children(child)) do
        if item:type() == "annotation" or item:type() == "marker_annotation" then
          local name = text(field(item, "name"), src):match("[%w_]+$")
          local info = { paths = {}, methods = {}, node = item }
          for _, arg in ipairs(children(field(item, "arguments"))) do
            if arg:type() ~= "element_value_pair" then
              vim.list_extend(info.paths, values(arg, src))
            else
              local key = text(field(arg, "key"), src)
              if key == "value" or key == "path" then
                vim.list_extend(info.paths, values(field(arg, "value"), src))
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
  local routes = {}

  for _, file in ipairs(files) do
    tick()
    local src = util.read(file)

    local function walk(node, prefixes)
      for _, child in ipairs(children(node)) do
        local kind = child:type()
        if kind == "class_declaration" or kind == "interface_declaration" or kind == "record_declaration" then
          local found = annotations(child, src)
          -- @FeignClient describe llamadas a otro servicio, no rutas propias.
          if not found.FeignClient and field(child, "body") then
            local own = found.RequestMapping and found.RequestMapping.paths or { "" }
            walk(field(child, "body"), own)
          end
        elseif kind == "method_declaration" then
          for name, info in pairs(annotations(child, src)) do
            if METHODS[name] then
              local line, col = util.pos(info.node)
              local methods = #info.methods > 0 and info.methods or { METHODS[name] }
              for _, prefix in ipairs(prefixes) do
                for _, path in ipairs(info.paths) do
                  for _, method in ipairs(methods) do
                    local full = util.join(util.join("", prefix), path)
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
