pub struct Orders;

impl Orders {
    fn routes() -> Router {
        Router::new().route("/{id}", get(show))
    }
}

pub fn router() -> Router {
    super::orders::Orders::routes().route("/", get(index))
}
