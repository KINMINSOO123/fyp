import { Router } from "express";
import { requireRole } from "../../middleware/requireRole.js";
import { PredictionController } from "./prediction.controller.js";
import { SevenDayPreviewService } from "./seven-day-preview.service.js";

const router = Router();
const controller = new PredictionController();

router.post("/", requireRole("BAKERY_MANAGER"), controller.generate);
router.get("/preview/seven-days", requireRole("BAKERY_MANAGER"),
  async (_req, res) => { res.json({ data: await new SevenDayPreviewService().get() }); });
router.get("/preview/thirty-days", requireRole("BAKERY_MANAGER"),
  async (_req, res) => { res.json({ data: await new SevenDayPreviewService().get(30) }); });
router.get("/next", controller.nextDay);
router.get("/:date", controller.listByDate);

export default router;
