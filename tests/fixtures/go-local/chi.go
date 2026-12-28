package chi

import "net/http"

type Router interface {
	http.Handler
}
