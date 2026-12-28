use crate::modules::{self, items, orders as pedidos};
use axum::{routing::{get, post}, Router};

const METRICS: &str = "/metrics";

pub fn build(debug: bool) -> Router {
    let public = Router::new().route("/login", post(login));
    let protected = Router::new()
        .route("/me", get(me))
        .route_layer(middleware::from_fn(auth));

    // La misma variable en varias versiones: el prefijo solo afecta a la anterior.
    let api = Router::new().route("/version", get(version));
    let api = Router::new().nest("/v1", api).merge(modules::api());

    let mut app = Router::new()
        // .route("/comentada", get(nada))
        .route("/", get(|| async { "hola" }))
        .route(METRICS, get(metrics))
        .nest("/api", api)
        .nest(
            "/items",
            items::routes(),
        )
        .nest("/pedidos", pedidos::router())
        .merge(public.merge(protected))
        .nest_service("/static", ServeDir::new("static"));

    if debug {
        app = app.route("/debug", get(debug_info));
    }
    app.with_state(AppState::new())
}

#[cfg(test)]
mod tests {
    #[tokio::test]
    async fn prueba() {
        let app = Router::new().route("/solo-en-tests", get(nada));
    }
}
