--- Django: `urlpatterns` con path/re_path/include y routers de Django REST Framework.
local Graph = require("rutas.graph")
local py = require("rutas.pymodules")
local util = require("rutas.util")

local M = {
  name = "django",
  lang = "python",
  globs = { "*.py" },
  pattern = [[\burlpatterns\b]],
}

local text, field, children = util.text, util.field, util.children

function M.scan(files, root, tick)
  local graph = Graph.new()
  local find = py.index(files, root)

  for _, file in ipairs(files) do
    tick()
    local src = util.read(file) or ""
    local tree = util.parse(src, "python")

    local visit

    local function pattern(call, name, prefix)
      local pos, named = py.args(call)
      local first = pos[1] or named("route", src)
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
        local target = py.args(view)[1]
        if target and target:type() == "tuple" then
          target = children(target)[1]
        end
        local module = target and py.string(target, src)
        if module then
          local other = find(module, file)
          if other then
            graph:edge(file, other, path)
          end
        elseif target and target:type() == "list" then
          visit(target, path)
        elseif target then
          local router = text(target, src):match("^([%w_]+)%.urls$")
          if router then
            graph:edge(file, file .. "#" .. router, path)
          end
        end
        return
      end

      local line, col = util.pos(call)
      graph:route(file, {
        method = "ANY",
        path = path,
        handler = util.short((text(view, src):gsub("%.as_view%(.*$", ""))),
        file = file,
        line = line,
        col = col,
      })
    end

    function visit(node, prefix)
      for _, child in ipairs(children(node)) do
        local handled = false
        if child:type() == "call" then
          local fn = field(child, "function")
          local name = text(fn, src)
          if name == "path" or name == "re_path" or name == "url" then
            pattern(child, name, prefix)
            handled = true
          elseif fn:type() == "attribute" and name:match("%.register$") then
            -- DRF: router.register("users", UserViewSet)
            local pos = py.args(child)
            local path = pos[2] and py.string(pos[1], src)
            if path then
              local line, col = util.pos(child)
              graph:route(file .. "#" .. text(field(fn, "object"), src), {
                method = "ANY",
                path = path .. "/",
                handler = util.short(text(pos[2], src)),
                file = file,
                line = line,
                col = col,
              })
              handled = true
            end
          end
        elseif child:type() == "attribute" and text(child, src):match("^[%w_]+%.urls$") then
          -- urlpatterns = router.urls
          graph:edge(file, file .. "#" .. text(field(child, "object"), src), prefix)
        end
        if not handled then
          visit(child, prefix)
        end
      end
    end

    visit(tree, "")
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
