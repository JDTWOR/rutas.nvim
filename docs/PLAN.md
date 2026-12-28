# Plan de trabajo

## Cómo funciona

1. `scan.lua` pide a ripgrep los archivos que mencionan cada framework.
2. Cada analizador de `frameworks/` los lee con tree-sitter y llena un grafo: los nodos son routers y las aristas dicen bajo qué prefijo se monta uno en otro.
3. `graph.lua` sube desde cada ruta hasta sus raíces y obtiene la ruta completa.
4. `picker.lua` muestra el resultado.

Una ruta es **parcial** (`~`) cuando su raíz es un router que nadie monta, o cuando parte del texto no es un literal. Si hay varias funciones posibles para una llamada, no se elige ninguna.

## Hecho

- [x] **Fase 1. Núcleo y Axum:** `route`, `nest`, `merge`, servicios, `on`, constantes, imports con alias, variables redefinidas y `routes!` de utoipa.
- [x] **Fase 2. Go:** net/http 1.22, gin, echo, chi, fiber y gorilla/mux; grupos pasados a otras funciones.
- [x] **Fase 3. Spring, FastAPI, Flask, Django y Blood.**
- [x] **Fase 4. Interfaz:** snacks.nvim o `vim.ui.select`, filtros, autocompletado y `:checkhealth`.
- [x] **Fase 5. Calidad:** ejemplos por framework y CI en varias versiones de Neovim.

## Por decidir, según el uso

- [ ] Express y NestJS.
- [ ] Actix Web y Rocket.
- [ ] Copiar la ruta o generar un `curl` desde el buscador.
- [ ] Avisar de rutas duplicadas.
- [ ] Nombres de vista en Django y métodos reales de sus vistas.

## Añadir un framework

Crea `lua/rutas/frameworks/<nombre>.lua` con esta forma y agrégalo a `scan.lua`:

```lua
return {
  name = "nombre",
  lang = "parser de tree-sitter",  -- opcional
  globs = { "*.ext" },
  pattern = "regex de ripgrep que delata los archivos",
  scan = function(files, root, tick) return rutas end,
}
```

Después añade un ejemplo en `tests/fixtures/<nombre>/` y su resultado en `tests/expected/<nombre>.txt`.
