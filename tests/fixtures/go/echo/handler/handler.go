package handler

type Handler struct{ db *DB }

type Other struct{}

func NewHandler(db *DB) *Handler {
	return &Handler{db: db}
}
