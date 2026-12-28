package main

import "github.com/gorilla/mux"

func main() {
	r := mux.NewRouter()
	api := r.PathPrefix("/api").Subrouter()
	api.HandleFunc("/books", books).Methods("GET", http.MethodPost)
}
