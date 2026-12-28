import { createRoute, OpenAPIHono } from "@hono/zod-openapi";

const showBook = createRoute({ method: "get", path: "/{id}", responses: {} });

export const books = new OpenAPIHono().get("/", list).openapi(showBook, show);
