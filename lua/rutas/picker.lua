local config = require("rutas.config")

local M = {}

local HIGHLIGHTS = {
  RutasGET = "DiagnosticOk",
  RutasPOST = "DiagnosticInfo",
  RutasPUT = "DiagnosticWarn",
  RutasPATCH = "DiagnosticWarn",
  RutasDELETE = "DiagnosticError",
  RutasANY = "Special",
  RutasHandler = "Function",
  RutasPartial = "DiagnosticWarn",
}

local function method_hl(method)
  return HIGHLIGHTS["Rutas" .. method] and "Rutas" .. method or "RutasANY"
end

--- Abre el archivo de una ruta y deja el salto en la lista (`<C-o>` vuelve).
---@param route rutas.Route
function M.jump(route)
  vim.cmd("normal! m'")
  if vim.api.nvim_buf_get_name(0) ~= route.file then
    vim.cmd.edit(vim.fn.fnameescape(route.file))
  end
  vim.api.nvim_win_set_cursor(0, { route.line, route.col })
  vim.cmd("normal! zz")
end

--- Acción que copia un texto de la ruta elegida.
local function copy(get)
  return function(picker, item)
    if item then
      local text = get(item.route)
      picker:close()
      vim.fn.setreg(vim.v.register, text)
      vim.notify("Copiado: " .. text, vim.log.levels.INFO, { title = "rutas.nvim" })
    end
  end
end

local function snacks(routes, title)
  local items = {}
  for i, route in ipairs(routes) do
    items[i] = {
      idx = i,
      text = table.concat({ route.method, route.path, route.handler, route.framework }, " "),
      file = route.file,
      pos = { route.line, route.col },
      route = route,
    }
  end
  Snacks.picker.pick({
    title = title,
    items = items,
    actions = {
      rutas_path = copy(function(route)
        return route.path
      end),
      rutas_curl = copy(function(route)
        return require("rutas.url").curl(route, config.options.base_url)
      end),
    },
    win = {
      input = {
        keys = {
          ["<a-y>"] = { "rutas_path", mode = { "n", "i" }, desc = "Copiar la ruta" },
          ["<a-c>"] = { "rutas_curl", mode = { "n", "i" }, desc = "Copiar como curl" },
        },
      },
    },
    format = function(item, picker)
      local route = item.route
      local out = {
        { ("%-7s "):format(route.method), method_hl(route.method) },
        { route.partial and "~ " or "  ", "RutasPartial" },
        { route.path },
        { "  " },
      }
      if route.handler ~= "" then
        out[#out + 1] = { route.handler, "RutasHandler" }
        out[#out + 1] = { "  " }
      end
      vim.list_extend(out, Snacks.picker.format.filename(item, picker))
      return out
    end,
  })
end

local function select(routes, title, root)
  vim.ui.select(routes, {
    prompt = title,
    format_item = function(route)
      local file = vim.fs.relpath(root, route.file) or route.file
      return ("%-7s %s%s  %s  %s:%d"):format(
        route.method,
        route.partial and "~ " or "",
        route.path,
        route.handler,
        file,
        route.line
      )
    end,
  }, function(route)
    if route then
      M.jump(route)
    end
  end)
end

---@param routes rutas.Route[]
function M.open(routes, title, root)
  for name, link in pairs(HIGHLIGHTS) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end
  local kind = config.options.picker
  if kind == "auto" then
    kind = _G.Snacks and Snacks.picker and "snacks" or "select"
  end
  if kind == "snacks" then
    snacks(routes, title)
  else
    select(routes, title, root)
  end
end

return M
