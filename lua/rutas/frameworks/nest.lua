--- NestJS: controladores con decoradores, prefijo global y versión en la URI.
local js = require("rutas.jslang")
local util = require("rutas.util")

local M = {
  name = "nest",
  lang = { "typescript" },
  globs = { "*.ts" },
  marker = [[@nestjs/common]],
  pattern = [[@Controller\(|setGlobalPrefix\(|enableVersioning\(]],
}

local METHODS = {
  Get = "GET",
  Post = "POST",
  Put = "PUT",
  Delete = "DELETE",
  Patch = "PATCH",
  Options = "OPTIONS",
  Head = "HEAD",
  All = "ANY",
  Sse = "GET",
}

local text, field, children = util.text, util.field, util.children

--- Textos de un argumento: "x", ["x", "y"] o algo que no se sabe leer.
local function strings(node, src)
  if not node then
    return { "" }
  elseif node:type() == "array" then
    local out = {}
    for _, item in ipairs(children(node)) do
      vim.list_extend(out, strings(item, src))
    end
    return out
  end
  return { js.string(node, src) or util.unknown(text(node, src)) }
end

--- Nombre y primer argumento de `@Nombre(arg)`.
local function decorator(node, src)
  local call = children(node)[1]
  if call and call:type() == "call_expression" then
    return text(field(call, "function"), src), children(field(call, "arguments"))[1]
  end
end

function M.scan(files, _, tick)
  local routes, prefixes, versioned = {}, {}, {}
  local controllers = {}

  for _, file in ipairs(files) do
    tick()
    local src = util.read(file) or ""
    local tree = util.parse(src, "typescript")

    local function walk(node, inherited)
      local pending = vim.list_extend({}, inherited or {})
      for _, child in ipairs(children(node)) do
        local kind = child:type()
        if kind == "decorator" then
          pending[#pending + 1] = child
        elseif kind == "class_declaration" or kind == "abstract_class_declaration" then
          for _, item in ipairs(children(child)) do
            if item:type() == "decorator" then
              pending[#pending + 1] = item
            end
          end
          for _, item in ipairs(pending) do
            local name, arg = decorator(item, src)
            if name == "Controller" then
              table.insert(controllers, { file = file, src = src, arg = arg, body = field(child, "body") })
            end
          end
          pending = {}
        elseif kind == "export_statement" then
          walk(child, pending)
          pending = {}
        elseif kind == "call_expression" and field(child, "function"):type() == "member_expression" then
          local name = text(field(field(child, "function"), "property"), src)
          local arg = children(field(child, "arguments"))[1]
          if name == "setGlobalPrefix" and arg then
            prefixes[#prefixes + 1] = { file = file, prefix = strings(arg, src)[1] }
          elseif name == "enableVersioning" and not (arg and text(arg, src):find("VersioningType%.[HMC]")) then
            versioned[#versioned + 1] = { file = file, prefix = true }
          end
          walk(child)
        else
          walk(child)
        end
      end
    end
    walk(tree)
  end

  --- En un monorepo hay varios main.ts: vale el que comparte más carpetas.
  local function nearest(list, file)
    local best, score
    for _, item in ipairs(list) do
      local dir = vim.fs.dirname(item.file) .. "/"
      while not vim.startswith(file, dir) do
        dir = vim.fs.dirname(dir:sub(1, -2)) .. "/"
      end
      if not score or #dir > score then
        best, score = item.prefix, #dir
      end
    end
    return best
  end

  for _, controller in ipairs(controllers) do
    tick()
    local src, file = controller.src, controller.file
    local arg, version = controller.arg, nil
    if arg and arg:type() == "object" then
      local object = arg
      arg = nil
      for _, pair in ipairs(children(object)) do
        local key = pair:type() == "pair" and text(field(pair, "key"), src)
        if key == "path" then
          arg = field(pair, "value")
        elseif key == "version" then
          version = js.string(field(pair, "value"), src)
        end
      end
    end

    local pending = {}
    for _, member in ipairs(children(controller.body)) do
      if member:type() == "decorator" then
        pending[#pending + 1] = member
      else
        local own_version = version
        for _, item in ipairs(pending) do
          local name, value = decorator(item, src)
          if name == "Version" and value then
            own_version = js.string(value, src)
          end
        end
        local prefix = util.join("", nearest(prefixes, file) or "")
        if own_version and nearest(versioned, file) then
          prefix = util.join(prefix, "v" .. own_version)
        end
        for _, item in ipairs(pending) do
          local name, value = decorator(item, src)
          for _, base in ipairs(METHODS[name] and strings(arg, src) or {}) do
            for _, path in ipairs(strings(value, src)) do
              local full = util.join(util.join(prefix, base, true), path, true)
              full = full == "" and "/" or full
              local line, col = util.pos(item)
              routes[#routes + 1] = {
                method = METHODS[name],
                path = full,
                handler = field(member, "name") and text(field(member, "name"), src) or "",
                file = file,
                line = line,
                col = col,
                framework = M.name,
                partial = full:find("‹", 1, true) ~= nil,
              }
            end
          end
        end
        pending = {}
      end
    end
  end
  return routes
end

return M
