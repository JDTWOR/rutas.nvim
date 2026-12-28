pub mod docs;
pub mod items;
pub mod orders;
pub mod orphan;

pub fn api() -> OpenApiRouter<AppState> {
    OpenApiRouter::new().nest("/docs", docs::router())
}
