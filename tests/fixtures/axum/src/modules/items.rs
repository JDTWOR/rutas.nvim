use axum::routing::{delete, get, on, MethodFilter};

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/", get(index).post(create))
        .route("/{id}", get(show)
            .put(update)
            .delete(remove))
        .route("/{id}/raw", axum::routing::get(raw))
        .route("/{id}/on", on(MethodFilter::PATCH, patch_item))
}
