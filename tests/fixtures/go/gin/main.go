package main

import (
	"demo/gin/users"

	"github.com/gin-gonic/gin"
)

func main() {
	r := gin.Default()
	r.GET("/ping", func(c *gin.Context) {})
	v1 := r.Group("/v1")
	{
		v1.POST("/login", auth(), login)
	}
	users.Register(v1.Group("/users"))
	r.Handle("PATCH", "/raw", raw)
}
