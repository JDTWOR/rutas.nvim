# rutas.nvim

[![CI](https://github.com/JDTWOR/rutas.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/JDTWOR/rutas.nvim/actions/workflows/ci.yml)

Busca las rutas HTTP de tu proyecto y salta a su código, sin arrancar el servidor. Entiende frameworks de Rust, Go, Java, Python, Node y Blood.

*Find every HTTP route in your project from Neovim, with full paths resolved across files.*

```text
GET       /api/v1/items              list      src/modules/items/api.rs
POST      /api/v1/items              create    src/modules/items/api.rs
DELETE    /api/v1/items/{id}         remove    src/modules/items/api.rs
GET     ~ /huerfana                  index     src/modules/orphan.rs
```

- **Rutas completas.** Sigue `.nest()`, `.merge()`, grupos, `include_router` y similares entre archivos.
- **Lee el código con tree-sitter.** Entiende rutas partidas en varias líneas y no cuenta las comentadas.
- **No inventa.** Si no sabe dónde se monta un router, marca la ruta con `~`.
- **De la URL al handler.** Pon el cursor en `fetch("/api/items/3")` o `hx-get="/items"` y salta al código que la atiende.
- **Ve lo que ves tú.** Usa los cambios sin guardar de los archivos abiertos.

## Frameworks

| Lenguaje | Soporte |
| --- | --- |
| Rust | Axum (con `utoipa-axum`), Actix Web, Rocket |
| Go | net/http, gin, echo, chi, fiber, gorilla/mux |
| Java | Spring con anotaciones, constantes y `context-path` |
| Python | FastAPI, Flask (con MethodView y Flask-RESTful), Django y Django REST Framework |
| JavaScript y TypeScript | Express, Hono (con `zod-openapi`), Fastify (con `autoload`), NestJS |
| Blood | Anotaciones `@http.*` |

## Instalación

Necesita Neovim 0.12+, [ripgrep](https://github.com/BurntSushi/ripgrep) y el parser de tree-sitter de tu lenguaje (`:TSInstall rust`). Con [snacks.nvim](https://github.com/folke/snacks.nvim) usa su buscador con vista previa; sin él, `vim.ui.select`.

Con [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "JDTWOR/rutas.nvim",
  cmd = "Rutas",
  keys = {
    { "<leader>fu", "<cmd>Rutas<cr>", desc = "Rutas HTTP" },
    { "<leader>fU", "<cmd>Rutas cursor<cr>", desc = "Ir a la ruta de esta URL" },
  },
  opts = {},
}
```

## Uso

```vim
:Rutas              " todas las rutas
:Rutas post         " solo POST
:Rutas get delete   " GET y DELETE
:Rutas axum post    " POST de Axum
:Rutas /items/42    " la ruta que atiende esa URL
:Rutas cursor       " la que atiende la URL bajo el cursor
:Rutas repetidas    " mismo método y misma ruta dos veces en una aplicación
:checkhealth rutas  " comprobar requisitos
```

Si una URL solo encaja con una ruta, salta directamente; `<C-o>` vuelve. Acepta direcciones enteras, huecos como `${id}` o `{{ item.id }}`, y URLs a las que les falta el prefijo. Si la línea dice el método (`hx-post`, `api.delete`), lo tiene en cuenta.

En el buscador de snacks, `<A-y>` copia la ruta y `<A-c>` la copia como `curl`.

`ANY` son rutas que aceptan cualquier método, así que también salen al filtrar por uno. En Django el método sale de la vista (clases genéricas, `@api_view`, ViewSets); si no se puede saber, es `ANY`.

## Configuración

No hace falta copiar nada; estas son las opciones.

```lua
opts = {
  picker = "auto",  -- "snacks" o "select"
  base_url = "http://localhost:3000",  -- para los `curl`
  root = nil,       -- ruta, o función(buf) que la devuelve; por defecto, la raíz de git
  frameworks = { spring = false },  -- todos activos; pon a false los que no quieras buscar
  exclude = { "**/node_modules/**", "**/target/**", "**/tests/**" --[[ … ]] },
}
```

`exclude` sustituye la lista entera; está completa en [`config.lua`](lua/rutas/config.lua). También se respeta `.gitignore`.

Colores: `RutasGET`, `RutasPOST`, `RutasPUT`, `RutasPATCH`, `RutasDELETE`, `RutasANY`, `RutasHandler` y `RutasPartial`.

## Límites

Lee el código, no lo ejecuta. No ve rutas creadas en bucles, con macros propias o con textos calculados; en ese último caso muestra el trozo desconocido entre `‹ ›`. En Go, si un router pasa por una interfaz con varias implementaciones, la ruta queda como parcial.

## Desarrollo

```sh
./scripts/parsers.sh     # una vez: compila los parsers de prueba
nvim -l tests/run.lua
```

Cada framework es un archivo en `lua/rutas/frameworks/`. El diseño y lo que viene están en [docs/PLAN.md](docs/PLAN.md).

## Licencia

MIT
