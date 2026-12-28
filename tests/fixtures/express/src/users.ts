import { Router } from "express";

const router = Router();
export const audit = Router();
const lost = Router();

router.get("/:id", validate, controller.show);
router.delete("/:id", controller.remove);
audit.post("/audit", controller.audit);
lost.get("/perdida", controller.show);

export default router;
