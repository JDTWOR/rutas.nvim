--- De una URL concreta (`/users/42`, `${API}/users/${id}`) a la ruta que la atiende.
local M = {}

--- Marca un trozo que solo se sabe al ejecutar: `${id}`, `{{ id }}`, `{}`.
local HOLE = "\1"

local VERBS = { get = true, post = true, put = true, patch = true, delete = true, head = true, options = true }

local MIME =
  { application = true, text = true, image = true, audio = true, video = true, multipart = true, font = true }

local function split(path)
  return vim.split(path, "/", { trimempty = true })
end

--- Quita grupos con nombre de Django: `(?P<slug>[-\w]+)` pasa a `{slug}`.
local function plain(path)
  path = path:gsub("‹.-›", "{x}"):gsub("%b()", function(group)
    return group:match("^%(%?P<[%w_]+>") and "{x}" or nil
  end)
  return (
    path:gsub("/%?$", ""):gsub("%b{}", function(param)
      -- Las expresiones de dentro pueden llevar barras y dos puntos.
      return (param:find("^{%*") or param:find("%.%.%.}$") or param:find(":path}$") or param:find(":%.[%*%+]}$"))
          and "{*}"
        or "{x}"
    end)
  )
end

--- Segmentos de una ruta: texto fijo, parámetro, mezcla de ambos o "el resto".
---@return { kind: "static"|"param"|"mixed"|"rest", value: string }[]
local function compile(path)
  local out = {}
  for _, part in ipairs(split(plain(path))) do
    if part == "{*}" or part:find("^%*") or part:find("^<path:") or part:find("^<.*%.%.>$") then
      out[#out + 1] = { kind = "rest", value = part }
      break
    elseif part:find("^{x}$") or part:find("^:[%w_]+[%?]?$") or part:find("^<[^<>]*>$") then
      out[#out + 1] = { kind = "param", value = part }
    elseif part:find("{x}", 1, true) or part:find("^:") or part:find("<[^<>]*>") then
      local pattern = part:gsub("^:[%w_]+%b()", "{x}"):gsub("<[^<>]*>", "{x}"):gsub(":[%a_][%w_]*", "{x}")
      pattern = vim.pesc(pattern):gsub("{x}", ".+")
      out[#out + 1] = { kind = "mixed", value = "^" .. pattern .. "$" }
    else
      out[#out + 1] = { kind = "static", value = part }
    end
  end
  return out
end

--- Puntos de un tramo; nil si no encaja. Lo fijo vale más que un parámetro.
local function score(route, r, url, u)
  local total, static = 0, 0
  while true do
    local want, got = route[r], url[u]
    if want and want.kind == "rest" then
      return total, static
    elseif not want or not got then
      if want or got then
        return nil
      end
      return total, static
    end
    local hole = got:find(HOLE, 1, true) ~= nil
    if want.kind == "static" then
      if want.value == got then
        total, static = total + 4, static + 1
      elseif got ~= HOLE then
        return nil
      end
    elseif want.kind == "param" then
      total = total + 2
    elseif hole or got:find(want.value) then
      total = total + 3
    else
      return nil
    end
    r, u = r + 1, u + 1
  end
end

--- Deja una URL en su ruta. `loose` indica que puede faltarle el principio.
---@return string path, boolean loose
function M.clean(url)
  url = url:gsub("%${.-}", HOLE):gsub("{{.-}}", HOLE):gsub("{%%.-%%}", HOLE):gsub("%b{}", HOLE)
  url = url:gsub("[%?#].*$", ""):gsub("^%a[%w+.-]*://[^/]*", "")
  local loose = url:sub(1, 1) ~= "/"
  if url:sub(1, 1) == HOLE and url:find("/", 1, true) then
    url = url:gsub("^[^/]*", "") -- `${API}/users`
  end
  return url, loose
end

--- Las rutas que mejor encajan con una URL.
---@param routes rutas.Route[]
---@return rutas.Route[]
function M.match(routes, url)
  local path, loose = M.clean(url)
  local parts = split(path)
  -- 1: entera; 2: a la URL o a la ruta le falta el prefijo.
  local levels = { {}, {} }
  local function keep(level, points, route)
    local best = levels[level]
    if not best.points or points > best.points then
      levels[level] = { points = points, route }
    elseif points == best.points then
      best[#best + 1] = route
    end
  end
  for _, route in ipairs(routes) do
    local segments = compile(route.path)
    local points = score(segments, 1, parts, 1)
    if points then
      keep(1, points, route)
    end
    for skip = 1, #parts > 0 and #segments - 1 or 0 do
      local found, static = score(segments, skip + 1, parts, 1)
      if found and static > 0 then
        keep(loose and 1 or 2, found, route)
      end
    end
    for skip = 1, #segments > 0 and #parts - 1 or 0 do
      local found, static = score(segments, 1, parts, skip + 1)
      if found and static > 0 then
        keep(2, found, route)
      end
    end
  end
  local out = levels[1][1] and levels[1] or levels[2]
  out.points = nil
  if #out == 0 and path:find("[^/]" .. HOLE .. "$") then
    return M.match(routes, (path:gsub(HOLE .. "$", ""))) -- `/users${query}`
  end
  return out
end

--- Forma de una ruta sin los nombres de sus parámetros: `/users/{id}` y
--- `/users/:name` chocan. Los que llevan una condición se dejan como están.
function M.shape(path)
  local parts = vim.tbl_map(function(part)
    if part:find("^{[%w_]+}$") or part:find("^:[%w_]+$") or part:find("^<[%w_]+>$") then
      return "{}"
    end
    return part
  end, vim.split(path, "/"))
  return table.concat(parts, "/")
end

--- URL que hay en una línea, bajo la columna `col` (desde 0) o la primera.
---@return string? url, string? method
function M.under(line, col)
  -- Los huecos se tapan sin cambiar el largo, porque pueden llevar comillas.
  local function hide(text)
    return HOLE:rep(#text)
  end
  local hidden = line:gsub("%${.-}", hide):gsub("{{.-}}", hide):gsub("{%%.-%%}", hide):gsub("{[%w_%.]*}", hide)
  local first
  local from = 1
  while true do
    local start, _, quote = hidden:find("([\"'`])", from)
    local stop = start and hidden:find(quote, start + 1, true)
    if not stop then
      break
    end
    local text = hidden:sub(start + 1, stop - 1):gsub(HOLE .. "+", HOLE)
    local mime = text:find("^%l+/[%w.+-]+$") and MIME[text:match("^%l+")]
    if text:find("/", 1, true) and not text:find("%s") and not mime then
      -- "/users/" + id
      if text:find("/$") and hidden:find("^%s*[%+%.]%s*[%w_(]", stop + 1) then
        text = text .. HOLE
      end
      local item = { text = text, before = hidden:sub(1, start - 1), after = hidden:sub(stop + 1) }
      if col + 1 >= start and col + 1 <= stop then
        first = item
        break
      end
      first = first or item
    end
    from = stop + 1
  end
  if not first then
    return nil
  end
  local before = first.before
  local method = before:match("hx%-(%a+)%s*=%s*$")
    or before:match("[%.:](%a+)%s*%(%s*[^%s\"'`,(]*$")
    or before:match("[%.:](%a+)%s*%b<>%s*%(%s*$")
    or hidden:match("[mM]ethod%s*[:=]%s*[\"'](%a+)[\"']")
  if before:find("fetch%($") then
    -- Sin `method` en sus opciones, fetch hace un GET.
    local options = first.after:match("^%s*,%s*(%b{})%s*%)")
    local closed = options or first.after:find("^%s*%)")
    method = (options or first.after):match("method%s*:%s*[\"'](%a+)[\"']") or (closed and "get") or nil
  elseif not method and before:find("href=$") then
    method = "get"
  end
  method = method and method:lower()
  return first.text, VERBS[method] and method:upper() or nil
end

--- Comando para llamar a una ruta desde la terminal.
function M.curl(route, base)
  local path = plain(route.path)
  if path == route.path or not route.path:find("[‹(]") then
    path = route.path:gsub("{%*?([%w_]*)[^{}]*}", ":%1"):gsub("<[^<>]-([%w_]+)%.*>", ":%1")
  else
    path = path:gsub("%b{}", ":x")
  end
  local url = base:gsub("/+$", "") .. path
  local quoted = "'" .. url:gsub("'", "'\\''") .. "'"
  if route.method == "WS" then
    return "websocat " .. quoted:gsub("^'http", "'ws")
  elseif route.method == "GET" or route.method == "ANY" then
    return "curl " .. quoted
  elseif route.method == "HEAD" then
    return "curl -I " .. quoted
  end
  local cmd = ("curl -X %s %s"):format(route.method, quoted)
  if route.method == "POST" or route.method == "PUT" or route.method == "PATCH" then
    cmd = cmd .. " -H 'Content-Type: application/json' -d '{}'"
  end
  return cmd
end

return M
