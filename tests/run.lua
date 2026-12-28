-- Uso: nvim -l tests/run.lua
-- Los parsers se buscan en .tests/site (scripts/parsers.sh) y en tu instalación.
local here = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))))
vim.opt.rtp:prepend(vim.fn.stdpath("data") .. "/site")
vim.opt.rtp:prepend(here .. "/.tests/site")
vim.opt.rtp:prepend(here)
vim.cmd.runtime("plugin/rutas.lua")

local scan = require("rutas.scan")
local failed, passed = 0, 0

local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
    print("ok    " .. name)
  else
    failed = failed + 1
    print("FALLA " .. name .. "\n" .. err)
  end
end

local function same(expected, actual)
  if not vim.deep_equal(expected, actual) then
    error(vim.text.diff(table.concat(expected, "\n") .. "\n", table.concat(actual, "\n") .. "\n", { ctxlen = 0 }), 2)
  end
end

--- Resultado como líneas `MÉTODO ruta handler`; `~` marca las parciales.
local function lines(fixture)
  local routes, problems = scan.sync(here .. "/tests/fixtures/" .. fixture)
  assert(#problems == 0, table.concat(problems, "\n"))
  local out = vim.tbl_map(function(r)
    return ("%s %s%s %s"):format(r.method, r.partial and "~" or "", r.path, r.handler)
  end, routes)
  table.sort(out)
  return out, routes
end

for _, file in ipairs(vim.fn.sort(vim.fn.glob(here .. "/tests/expected/*.txt", true, true))) do
  local name = vim.fn.fnamemodify(file, ":t:r")
  test(name, function()
    same(vim.fn.readfile(file), (lines(name)))
  end)
end

test("la posición apunta al código de la ruta", function()
  local _, routes = lines("axum")
  for _, r in ipairs(routes) do
    if r.path == "/items/{id}" and r.method == "DELETE" then
      local line = vim.fn.readfile(r.file)[r.line]
      assert(line:sub(r.col + 1):match("^delete%(remove%)"), line)
      return
    end
  end
  error("no está DELETE /items/{id}")
end)

test("usa los cambios sin guardar del buffer", function()
  local file = here .. "/tests/fixtures/blood/api.blood"
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.api.nvim_buf_set_lines(0, 2, 3, false, { '    @http.get(path: "/sin-guardar")' })
  local out = lines("blood")
  vim.cmd("bwipeout!")
  assert(vim.tbl_contains(out, "GET /sin-guardar ver"), table.concat(out, "\n"))
end)

test("el modo asíncrono da lo mismo", function()
  local result
  scan.async(here .. "/tests/fixtures/axum", function(routes)
    result = routes
  end)
  assert(vim.wait(10000, function()
    return result ~= nil
  end))
  assert(vim.deep_equal(result, (scan.sync(here .. "/tests/fixtures/axum"))))
end)

test("argumentos y filtros", function()
  local rutas = require("rutas")
  local methods, frameworks = rutas.parse_args({ "POST", "axum" })
  local routes = {
    { method = "POST", framework = "axum" },
    { method = "GET", framework = "axum" },
    { method = "ANY", framework = "axum" },
    { method = "POST", framework = "go" },
  }
  assert(#rutas.filter(routes, methods, frameworks) == 2)
  assert(rutas.parse_args({ "nada" }) == nil)
end)

test(":Rutas abre el selector y salta a la ruta", function()
  require("rutas").setup({ picker = "select", root = here .. "/tests/fixtures/axum" })
  local shown
  vim.ui.select = function(items, opts, choose)
    shown = opts.format_item(items[1])
    choose(items[1])
  end
  vim.cmd("Rutas delete axum")
  assert(vim.wait(10000, function()
    return shown ~= nil
  end))
  assert(shown:find("src/", 1, true), shown)
  assert(vim.api.nvim_buf_get_name(0):find("tests/fixtures/axum/src/", 1, true))
end)

test("un framework desactivado no se busca", function()
  require("rutas").setup({ frameworks = { blood = false } })
  same({}, (lines("blood")))
end)

print(("\n%d bien, %d mal"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
