import express, { Router } from "express";
import users, { audit as auditRouter } from "./users";
import { ApiRoutes } from "@/api.js";
import registerHealth from "./health";
import { BASE } from "./config";
const legacy = require("./legacy");

const app = express();
const v1 = Router();

app.use(express.json());
app.use("/api/v1", auth, v1);
v1.use("/users", users);
v1.use(auditRouter);
app.use(BASE, new ApiRoutes().router);
app.use("/legacy", legacy);
registerHealth(app);

app.get("/", (req, res) => res.send("hola"));
// app.get("/comentada", nada);
app.route("/books").get(listBooks).post(createBook);
app.get(["/a", "/b"], both);
app.get("title");
cache.get("/no-es-ruta", fallback);
