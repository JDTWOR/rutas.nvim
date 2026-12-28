import { Hono } from "hono";
import { books } from "./books";

const app = new Hono().basePath("/api");

app.get("/", (c) => c.text("hola"));
app.on(["PUT", "DELETE"], "/multi", handler);
const routes = app.route("/books", books).post("/chained", handler);

export default app;
