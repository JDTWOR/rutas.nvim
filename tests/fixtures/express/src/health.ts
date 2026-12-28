import type { Express } from "express";

export default function (app: Express) {
  app.get("/health", check);
}
