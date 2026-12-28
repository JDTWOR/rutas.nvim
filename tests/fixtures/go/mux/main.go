package main

import "github.com/gorilla/mux"

func main() {
	r := mux.NewRouter()
	api := r.PathPrefix("/api").Subrouter()
	api.HandleFunc("/books", books).Methods("GET", http.MethodPost)
}

func builder(r *mux.Router) {}

func other() {
	r := mux.NewRouter()
	r.Methods("DELETE").Path("/built/{id}").HandlerFunc(built)
	r.PathPrefix("/files/").Handler(http.FileServer(dir))
}
