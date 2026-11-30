const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser } = require("../middleware/requireUser");
const {
  cancelPack,
  getPack,
  listMine,
  markDelivered,
  markMissed,
  packStatement,
  pausePack,
  skipDrop,
  unskipDrop,
} = require("../lib/subscriptions/subscriptionActions");

const router = express.Router();

router.get(
  "/mine",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await listMine(prisma, req.user));
  })
);

router.get(
  "/:id/statement",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await packStatement(prisma, req.user, req.params.id));
  })
);

router.get(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await getPack(prisma, req.user, req.params.id));
  })
);

router.post(
  "/:id/skip",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await skipDrop(prisma, req.user, req.params.id, req.body || {}));
  })
);

router.post(
  "/:id/pause",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await pausePack(prisma, req.user, req.params.id, req.body || {}));
  })
);

router.post(
  "/:id/unskip",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await unskipDrop(prisma, req.user, req.params.id, req.body || {}));
  })
);

router.post(
  "/:id/cancel",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await cancelPack(prisma, req.user, req.params.id, req.body || {}, "buyer"));
  })
);

router.post(
  "/:id/drops/:dropId/delivered",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await markDelivered(prisma, req.user, req.params.id, req.params.dropId));
  })
);

router.post(
  "/:id/drops/:dropId/missed",
  requireUser,
  asyncHandler(async (req, res) => {
    res.json(await markMissed(prisma, req.user, req.params.id, req.params.dropId));
  })
);

module.exports = router;
