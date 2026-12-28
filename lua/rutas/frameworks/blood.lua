--- Blood: anotaciones `@http.get(path: "/x")`. Se leen línea a línea para no
--- depender de que el parser de tree-sitter esté instalado.
local util = require("rutas.util")

local M = {
  name = "blood",
  globs = { "*.blood" },
  pattern = [[@http\.\w+\(]],
}

local METHODS = { get = "GET", post = "POST", put = "PUT", delete = "DELETE", patch = "PATCH", head = "HEAD" }

function M.scan(files, _, tick)
  local routes = {}
  for _, file in ipairs(files) do
    tick()
    local pending = {}
    for i, line in ipairs(vim.split(util.read(file) or "", "\n", { plain = true })) do
      local indent, method, args = line:match("^(%s*)@http%.(%w+)%((.*)")
      local path = args and args:match('path:%s*"([^"]*)"')
      local fn = line:match("^%s*fn%s+([%w_]+)") or line:match("^%s*pub%s+fn%s+([%w_]+)")
      if path and METHODS[method] then
        local route = {
          method = METHODS[method],
          path = path,
          handler = "",
          file = file,
          line = i,
          col = #indent,
          framework = M.name,
          partial = false,
        }
        routes[#routes + 1] = route
        pending[#pending + 1] = route
      elseif fn then
        for _, route in ipairs(pending) do
          route.handler = fn
        end
        pending = {}
      end
    end
  end
  return routes
end

return M
