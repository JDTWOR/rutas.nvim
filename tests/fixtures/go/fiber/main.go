package main

import "github.com/gofiber/fiber/v3"

type Server struct {
	app *fiber.App
}

func NewServer() *Server {
	s := &Server{app: fiber.New()}
	s.routes()
	return s
}

func (s *Server) routes() {
	// Un middleware no es un subrouter.
	v1 := s.app.Group("/fiber", func(c fiber.Ctx) error { return c.Next() })
	v1.Get("/books/:id", getBook)
	v1.Route("/admin", adminRoutes)
	s.app.All("/all", anything)
	s.app.Add("PUT", "/added", added)
	value := c.Get("X-Header", "defecto")
}

func adminRoutes(r fiber.Router) {
	r.Post("/reset", reset)
}
