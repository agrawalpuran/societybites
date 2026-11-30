const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser } = require("../middleware/requireUser");
const {
  cancelPack,
  deliverToday,
  listSellerPacks,
  sellerBoard,
} = require("../lib/subscriptions/subscriptionActions");

const router = express.Router();

router.get(
  "/board",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await sellerBoard(prisma, req.user, req.query));
  })
);

router.get(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await listSellerPacks(prisma, req.user, req.query));
  })
);

router.post(
  "/deliver-today",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await deliverToday(prisma, req.user, req.body || {}));
  })
);

router.post(
  "/:id/cancel",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await cancelPack(prisma, req.user, req.params.id, req.body || {}, "seller"));
  })
);

module.exports = router;
