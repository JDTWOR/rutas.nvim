pub fn router() -> OpenApiRouter<AppState> {
    OpenApiRouter::new().routes(routes!(list, create))
}

#[utoipa::path(get, path = "/entries", responses((status = 200)))]
async fn list() {}

#[utoipa::path(
    post,
    path = "/entries",
    responses((status = 201))
)]
async fn create() {}
