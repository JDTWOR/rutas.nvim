package main

import "github.com/go-chi/chi/v5"

// El propio repo de chi: `chi.Router` es un tipo local.
func main() {
	r := chi.NewRouter()
	r.Route("/articles", func(r chi.Router) {
		r.Get("/{id}", show)
	})
}
