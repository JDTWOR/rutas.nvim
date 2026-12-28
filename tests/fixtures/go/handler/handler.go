package main

import "net/http"

type API struct{}

func main() {
	api := &API{}
	root := http.NewServeMux()
	root.Handle("/h/", http.StripPrefix("/h", api.Routes()))
	http.ListenAndServe(":8080", logging(root))
}

func (a *API) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /inner", a.inner)
	return logging(mux)
}
