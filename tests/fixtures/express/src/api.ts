import { Router } from "express";

export class ApiRoutes {
  public router = Router();

  constructor() {
    this.router.patch("/things", this.update);
  }
}
