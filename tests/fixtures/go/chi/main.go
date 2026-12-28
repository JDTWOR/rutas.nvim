package main

import "github.com/go-chi/chi/v5"

func main() {
	r := chi.NewRouter()
	r.Route("/articles", func(r chi.Router) {
		r.Get("/", list)
		r.With(paginate).Get("/page", page)
		r.Route("/{id}", func(r chi.Router) {
			r.Put("/", update)
		})
	})
	r.Group(func(r chi.Router) {
		r.Use(auth)
		r.Post("/private", private)
	})
	r.Mount("/admin", adminRouter())
}

func adminRouter() chi.Router {
	r := chi.NewRouter()
	r.Get("/stats", stats)
	return r
}
