#[macro_use]
extern crate rocket;

mod posts;

use rocket::fs::FileServer;

#[get("/")]
fn index() -> &'static str {
    "hola"
}

#[get("/search?<q>&<page>", rank = 2)]
fn search(q: &str, page: usize) {}

#[delete("/perdida")]
fn lost() {}

#[launch]
fn rocket() -> _ {
    let app = rocket::build().mount("/", routes![index, search]);
    app.mount("/api/posts", routes![posts::list, posts::create])
        .mount("/admin", posts::admin_routes())
        .mount("/public", FileServer::from("static"))
}
