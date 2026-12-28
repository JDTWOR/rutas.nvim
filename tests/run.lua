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

local url = require("rutas.url")

local function matches(paths, target)
  local routes = vim.tbl_map(function(path)
    return { path = path }
  end, paths)
  return vim.tbl_map(function(route)
    return route.path
  end, url.match(routes, target))
end

test("una URL lleva a la ruta más concreta", function()
  local paths = { "/users", "/users/{id}", "/users/me", "/users/{id}/posts", "/files/{*rest}", "/" }
  same({ "/users/me" }, matches(paths, "/users/me"))
  same({ "/users/{id}" }, matches(paths, "http://localhost:3000/users/42?x=1#y"))
  same({ "/users/{id}/posts" }, matches(paths, "/users/42/posts/"))
  same({ "/files/{*rest}" }, matches(paths, "/files/a/b/c"))
  same({ "/" }, matches(paths, "/"))
  same({}, matches(paths, "/nada/que/ver"))
end)

test("entiende los parámetros de cada framework", function()
  for _, path in ipairs({
    "/u/{id}",
    "/u/:id",
    "/u/<id>",
    "/u/<int:pk>/",
    "/u/{id:[0-9]+}",
    "/u/(?P<pk>[\\d]+)/?",
    "/u/<id..>",
    "/u/{path...}",
    "/u/{path:path}",
    "/u/*",
    "/u/‹ID›",
  }) do
    same({ path }, matches({ path, "/otra/x" }, "/u/42"))
  end
  same({ "/f/{name}.json" }, matches({ "/f/{name}.json", "/f/{name}" }, "/f/a.json"))
end)

test("URL con huecos o sin su prefijo", function()
  local paths = { "/api/users/{id}", "/api/users/me", "/api/users" }
  same({ "/api/users/{id}" }, matches(paths, "/api/users/${user.id}"))
  same({ "/api/users/{id}" }, matches(paths, "${API}/users/${id}"))
  same({ "/api/users" }, matches(paths, "users"))
  same({ "/api/users" }, matches(paths, "/api/users${query}"))
  same({ "/users/{id}" }, matches({ "/users/{id}" }, "/proxy/users/3"))
end)

test("lee la URL y el método de una línea", function()
  for _, case in ipairs({
    { [[<button hx-post="/tasks/{{ task.id }}/toggle">]], "/tasks/\1/toggle", "POST" },
    { [[<a href="/x/{{ url("a") }}">]], "/x/\1", "GET" },
    { [[const r = await fetch("/x");]], "/x", "GET" },
    { [[fetch("/x", {]], "/x" },
    { [[fetch("/x", { headers: h(1) }); fetch("/y", { method: "POST" })]], "/x", "GET" },
    { [[headers: { accept: "application/json" }]] },
    { [[  await api.delete<Item>(`/items/${id}`)]], "/items/\1", "DELETE" },
    { [[fetch("/users/" + id, { method: "PUT" })]], "/users/\1", "PUT" },
    { [[client.get(f"/users/{user_id}/x")]], "/users/\1/x", "GET" },
    { [[let r = get(&format!("/v1/{}/x", a))]], "/v1/\1/x" },
    { [[no hay "nada" aquí / de nada]] },
  }) do
    local found, method = url.under(case[1], 0)
    assert(found == case[2] and method == case[3], vim.inspect({ case, found, method }))
  end
  -- Con varias, la que está bajo el cursor.
  local line = [[{ a: "/uno", b: "/dos" }]]
  assert(url.under(line, line:find("dos")) == "/dos")
end)

test("copia un curl", function()
  local function curl(method, path)
    return url.curl({ method = method, path = path }, "http://h/")
  end
  assert(curl("GET", "/u/{id}") == "curl 'http://h/u/:id'")
  assert(curl("DELETE", "/u/<int:pk>/") == "curl -X DELETE 'http://h/u/:pk/'")
  assert(curl("POST", "/u") == "curl -X POST 'http://h/u' -H 'Content-Type: application/json' -d '{}'")
  assert(curl("WS", "/ws") == "websocat 'ws://h/ws'")
end)

test("rutas repetidas, solo dentro de la misma aplicación", function()
  local function route(method, path, root, extra)
    return vim.tbl_extend("force", { method = method, path = path, framework = "axum", roots = { root } }, extra or {})
  end
  local found = require("rutas").repeated({
    route("GET", "/u/{id}", "a"),
    route("GET", "/u/:name", "a"),
    route("GET", "/u/{id}", "b"),
    route("POST", "/u/{id}", "a"),
    route("GET", "/u/me", "a"),
    route("GET", "/r", "a", { ranked = true }),
    route("GET", "/r", "a"),
    route("GET", "/p", "a", { partial = true }),
    route("GET", "/p", "a", { partial = true }),
  })
  assert(#found == 2 and found[2].path == "/u/:name", vim.inspect(found))
end)

test(":Rutas <url> y :Rutas cursor van directos al handler", function()
  require("rutas").setup({ picker = "select", root = here .. "/tests/fixtures/fastify" })
  local function land(command)
    assert(
      vim.wait(10000, function()
        vim.wait(20)
        return vim.api.nvim_buf_get_name(0):find("fixtures/fastify") ~= nil
      end),
      command
    )
    return vim.api.nvim_get_current_line()
  end
  vim.cmd("enew! | Rutas /api/users/42")
  local line = land("url")
  assert(line:find('get<{ Params: P }>("/:id"', 1, true), line)
  vim.cmd("enew!")
  vim.api.nvim_set_current_line([[<form hx-post="/api/users">]])
  vim.cmd("Rutas cursor")
  line = land("cursor")
  assert(line:find('method: "POST"', 1, true), line)
end)

print(("\n%d bien, %d mal"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
