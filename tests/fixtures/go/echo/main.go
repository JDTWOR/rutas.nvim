package main

import (
	"demo/echo/handler"
	"demo/echo/server"
)

func main() {
	e := server.New()
	v1 := e.Group("/v1")
	h := handler.NewHandler(nil)
	h.Register(v1)
	other := &handler.Other{}
	other.Register(e.Group("/other"))
	e.Match([]string{"GET", "POST"}, "/match", both)
	e.Static("/assets", "public")
}
