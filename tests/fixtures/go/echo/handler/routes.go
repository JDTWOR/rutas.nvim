package handler

import "github.com/labstack/echo/v4"

const itemsPath = "/items"

// Dos tipos con el mismo método: hay que saber cuál se llama.
func (h *Handler) Register(g *echo.Group) {
	g.GET(itemsPath, h.List)
	g.POST(itemsPath+"/bulk", h.Bulk)
}

func (o *Other) Register(g *echo.Group) {
	g.DELETE("/:id", o.Remove)
}
