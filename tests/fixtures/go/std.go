package main

import "net/http"

func main() {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /notes/{id}", getNote)
	mux.HandleFunc("/any", anyNote)
	admin := http.NewServeMux()
	admin.HandleFunc("POST /users", createUser)
	mux.Handle("/admin/", http.StripPrefix("/admin", admin))
	http.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {})

	token := r.Header.Get("Authorization")
	cache.Get("/no-es-ruta")
	http.Get("/tampoco")
}
