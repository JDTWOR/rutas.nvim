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
      vim.cmd.edit(vim.fn.fnameescape(route.file))
      vim.api.nvim_win_set_cursor(0, { route.line, route.col })
      vim.cmd("normal! zz")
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
