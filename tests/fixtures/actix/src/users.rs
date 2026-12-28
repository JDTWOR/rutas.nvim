use actix_web::{post, web, Scope};

#[post("/users")]
async fn create() {}

pub fn configure(cfg: &mut web::ServiceConfig) {
    cfg.service(create).route("/users/{id}", web::patch().to(update));
}

pub fn admin() -> Scope {
    web::scope("/admin").route("/stats", web::get().to(stats))
}

pub fn unused(cfg: &mut web::ServiceConfig) {
    cfg.route("/perdida", web::get().to(stats));
}
