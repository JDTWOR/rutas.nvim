--- Busca los archivos con ripgrep y pasa cada grupo al analizador de su framework.
local config = require("rutas.config")

local M = {}

M.frameworks = { "axum", "actix", "rocket", "go", "spring", "python", "django", "express", "nest", "blood" }

local SLICE_MS = 12

--- Primer parser que falta de los que pide un framework.
local function missing_parser(langs)
  for _, lang in ipairs(type(langs) == "table" and langs or { langs }) do
    if not pcall(vim.treesitter.language.inspect, lang) then
      return lang
    end
  end
end

---@return string[] files, string? error
local function find_files(root, fw, pattern)
  local cmd = { "rg", "--files-with-matches", "--no-messages", "--no-require-git", "--sort=path" }
  for _, glob in ipairs(fw.globs) do
    vim.list_extend(cmd, { "-g", glob })
  end
  for _, dir in ipairs(config.options.exclude) do
    vim.list_extend(cmd, { "-g", "!" .. dir })
  end
  -- Desde la raíz, para que `exclude` no mire las carpetas que la contienen.
  vim.list_extend(cmd, { "-e", pattern, "--", "." })
  local ok, result = pcall(function()
    return vim.system(cmd, { text = true, cwd = root }):wait(20000)
  end)
  if not ok then
    return {}, "no se pudo ejecutar ripgrep (rg)"
  elseif result.code > 1 and result.stdout == "" then
    return {}, "ripgrep falló: " .. vim.trim(result.stderr or "")
  end
  local files = vim.split(result.stdout or "", "\n", { trimempty = true })
  return vim.tbl_map(function(file)
    return root .. "/" .. file:gsub("^%./", "")
  end, files)
end

---@param root string
---@param tick fun()
---@return rutas.Route[] routes, string[] problems
local function scan(root, tick)
  local routes, problems = {}, {}
  for _, name in ipairs(M.frameworks) do
    if config.options.frameworks[name] ~= false then
      local fw = require("rutas.frameworks." .. name)
      -- `marker` delata el framework; `pattern`, todos los archivos que hay que leer.
      local files, err = find_files(root, fw, fw.marker or fw.pattern)
      if not err and #files > 0 and fw.marker then
        files, err = find_files(root, fw, fw.pattern)
      end
      if err then
        return routes, { err }
      end
      if #files > 0 then
        local missing = missing_parser(fw.lang)
        if not missing then
          local ok, found = xpcall(fw.scan, debug.traceback, files, root, tick)
          if ok then
            vim.list_extend(routes, found)
          else
            problems[#problems + 1] = name .. ": " .. found
          end
        else
          problems[#problems + 1] = ("%s: falta el parser de tree-sitter `%s` (:TSInstall %s)"):format(
            name,
            missing,
            missing
          )
        end
      end
      tick()
    end
  end
  table.sort(routes, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    elseif a.method ~= b.method then
      return a.method < b.method
    elseif a.file ~= b.file then
      return a.file < b.file
    end
    return a.line < b.line
  end)
  return routes, problems
end

--- Analiza de una vez. Bloquea hasta terminar.
function M.sync(root)
  return scan(vim.fs.normalize(root), function() end)
end

--- Analiza a trozos para no congelar el editor.
---@param cb fun(routes: rutas.Route[], problems: string[])
function M.async(root, cb)
  local started = vim.uv.hrtime()
  local thread = coroutine.create(function()
    local routes, problems = scan(vim.fs.normalize(root), function()
      if (vim.uv.hrtime() - started) / 1e6 > SLICE_MS then
        coroutine.yield()
      end
    end)
    cb(routes, problems)
  end)
  local function step()
    started = vim.uv.hrtime()
    local ok, err = coroutine.resume(thread)
    if not ok then
      vim.notify(debug.traceback(thread, err), vim.log.levels.ERROR, { title = "rutas.nvim" })
    elseif coroutine.status(thread) ~= "dead" then
      vim.schedule(step)
    end
  end
  step()
end

return M
