package users

import "github.com/gin-gonic/gin"

func Register(rg *gin.RouterGroup) {
	rg.GET("/:id", show)
	rg.DELETE("/:id", remove)
}

func Lost(rg *gin.RouterGroup) {
	rg.GET("/perdida", show)
}
