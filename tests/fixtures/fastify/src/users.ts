import type { FastifyInstance } from "fastify";

export async function userRoutes(fastify: FastifyInstance) {
  fastify.get<{ Params: P }>("/:id", { schema: { params } }, async (request) => find(request));
  fastify.route({ method: "POST", url: "/", handler: createUser });
  fastify.route({ method: ["PUT", "PATCH"], url: "/:id", schema, handler: saveUser });
}

export async function orphan(fastify: FastifyInstance) {
  fastify.get("/perdida", nada);
}
