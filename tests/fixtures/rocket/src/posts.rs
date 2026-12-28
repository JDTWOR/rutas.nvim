use rocket::Route;

#[get("/")]
pub fn list() {}

#[post("/", format = "json", data = "<post>")]
pub fn create(post: Json<Post>) {}

#[put("/<id>")]
fn edit(id: i32) {}

pub fn admin_routes() -> Vec<Route> {
    routes![edit]
}
