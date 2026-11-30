const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser } = require("../middleware/requireUser");
const {
  browseMealPlans,
  createMealPlan,
  getMealPlan,
  listMyMealPlans,
  setMealPlanStatus,
  updateMealPlan,
} = require("../lib/subscriptions/mealPlan");
const {
  quoteMealPlan,
  subscribeToMealPlan,
} = require("../lib/subscriptions/subscriptionService");
const { sellerHoliday } = require("../lib/subscriptions/subscriptionActions");

const router = express.Router();

router.get(
  "/mine",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await listMyMealPlans(prisma, req.user));
  })
);

router.get(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    const sellerId = req.query.sellerId ? String(req.query.sellerId) : null;
    res.json(await browseMealPlans(prisma, req.user, sellerId));
  })
);

router.post(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    const plan = await createMealPlan(prisma, req.user, req.body);
    res.status(201).json(plan);
  })
);

router.post(
  "/:id/quote",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await quoteMealPlan(prisma, req.user, req.params.id, req.body));
  })
);

router.post(
  "/:id/subscribe",
  requireUser,
  asyncHandler(async (req, res) => {
    const subscription = await subscribeToMealPlan(prisma, req.user, req.params.id, req.body);
    res.status(201).json(subscription);
  })
);

router.post(
  "/:id/holiday",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await sellerHoliday(prisma, req.user, req.params.id, req.body || {}));
  })
);

router.patch(
  "/:id/status",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await setMealPlanStatus(prisma, req.user, req.params.id, req.body));
  })
);

router.patch(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await updateMealPlan(prisma, req.user, req.params.id, req.body));
  })
);

router.get(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await getMealPlan(prisma, req.user, req.params.id));
  })
);

module.exports = router;
