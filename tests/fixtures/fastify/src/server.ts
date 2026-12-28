import Fastify from "fastify";
import cors from "@fastify/cors";
import autoload from "@fastify/autoload";
import { userRoutes } from "./users.js";
import admin from "./admin.js";

const app = Fastify({ logger: true }).withTypeProvider<Provider>();

await app.register(cors, { origin: true });
await app.register(userRoutes, { prefix: "/api/users" });
app.register(admin, { prefix: "/admin" });
app.register(import("./lazy.js"), { prefix: "/lazy" });
app.register(autoload, { dir: path.join(import.meta.dirname, "auto"), options: { prefix: "/auto" } });
app.register(
  async (scope) => {
    scope.all("/any", handler);
    scope.register(async (deep) => { deep.get("/deep", handler); }, { prefix: "/two" });
  },
  { prefix: "/one" },
);
app.get("/health", async () => "ok");
const started = starts.get("/no-es-ruta", 1);
