local M = {}

---@param node TSNode
---@param src string
function M.text(node, src)
  return vim.treesitter.get_node_text(node, src)
end

---@param node TSNode
---@param name string
---@return TSNode?
function M.field(node, name)
  return node:field(name)[1]
end

--- Hijos con nombre, sin comentarios.
---@param node TSNode?
---@return TSNode[]
function M.children(node)
  local out = {}
  if node then
    for child in node:iter_children() do
      if child:named() and not child:type():find("comment") then
        out[#out + 1] = child
      end
    end
  end
  return out
end

--- Texto en una línea y recortado, para mostrar handlers y expresiones.
function M.short(text, max)
  max = max or 60
  text = vim.trim((text:gsub("%s+", " ")))
  return vim.fn.strchars(text) > max and vim.fn.strcharpart(text, 0, max - 1) .. "…" or text
end

--- Marca un trozo de ruta que no se puede saber leyendo el código.
function M.unknown(text)
  return "‹" .. M.short(text, 30) .. "›"
end

--- Une dos trozos de ruta con una sola barra.
---@param collapse? boolean  "/a" + "/" es "/a" (Axum) en vez de "/a/"
function M.join(a, b, collapse)
  if b == "" or (collapse and b == "/" and a ~= "") then
    return a
  end
  return (a:gsub("/+$", "")) .. "/" .. (b:gsub("^/+", ""))
end

---@param node TSNode
---@return integer line, integer col  línea desde 1, columna desde 0
function M.pos(node)
  local row, col = node:start()
  return row + 1, col
end

--- Contenido del archivo; si está abierto en un buffer, con los cambios sin guardar.
---@return string?
function M.read(file)
  local buf = vim.fn.bufnr("^" .. vim.fn.fnameescape(file) .. "$")
  if buf > 0 and vim.api.nvim_buf_is_loaded(buf) then
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
  end
  local fd = io.open(file, "r")
  if not fd then
    return nil
  end
  local src = fd:read("*a")
  fd:close()
  return src
end

---@return TSNode
function M.parse(src, lang)
  return vim.treesitter.get_string_parser(src, lang):parse()[1]:root()
end

return M
