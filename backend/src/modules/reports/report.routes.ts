import { Router } from "express";
import { ReportController } from "./report.controller.js";
import { requireRole } from "../../middleware/requireRole.js";

export const reportRouter = Router();
export const dashboardRouter = Router();
const controller = new ReportController();

reportRouter.get("/", controller.get);
reportRouter.get("/today-actions", requireRole("BAKERY_MANAGER"), controller.todayActions);
reportRouter.get("/home-stock", requireRole("BAKERY_MANAGER"), controller.homeStock);
reportRouter.get("/home-history", requireRole("BAKERY_MANAGER"), controller.homeHistory);
reportRouter.get("/categories", controller.categories);
reportRouter.get("/daily-records", controller.dailyRecords);
reportRouter.get("/disposal-evidence", controller.disposalEvidence);
reportRouter.get("/prediction-accuracy", requireRole("BAKERY_MANAGER"), controller.predictionAccuracy);
reportRouter.get("/prediction-accuracy/history", requireRole("BAKERY_MANAGER"), controller.predictionAccuracyHistory);
reportRouter.get("/export", controller.export);
dashboardRouter.get("/", controller.get);
