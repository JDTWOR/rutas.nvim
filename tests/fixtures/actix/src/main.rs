mod users;

use actix_web::{get, route, web, App, HttpResponse, HttpServer};

const API: &str = "/api";

#[get("/health")]
async fn health() -> HttpResponse {
    HttpResponse::Ok().finish()
}

#[route("/both", method = "GET", method = "POST")]
async fn both() -> HttpResponse {
    HttpResponse::Ok().finish()
}

/// Nadie la registra.
#[actix_web::delete("/lost")]
async fn lost() -> HttpResponse {
    HttpResponse::Ok().finish()
}

#[actix_web::main]
async fn main() -> std::io::Result<()> {
    HttpServer::new(move || {
        App::new()
            .wrap(Logger::default())
            .service((health, both))
            .service(
                web::scope(API)
                    .guard(guard::Host("x"))
                    .configure(users::configure)
                    .service(web::resource("/files/{id}").route(web::get().to(show)).route(web::put().to(save)))
                    .route("/ping", web::head().to(|| async { "pong" })),
            )
            .configure(|cfg| {
                cfg.service(web::resource("/inline").to(inline));
            })
            .service(users::admin())
    })
    .bind(("127.0.0.1", 8080))?
    .run()
    .await
}
