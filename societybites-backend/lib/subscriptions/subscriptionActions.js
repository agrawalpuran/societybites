const logger = require("../logger");
const { canViewKitchenAsOwner } = require("../sellerStaff");
const { activateSubscription, PACK_TRANSACTION } = require("./subscriptionService");
const { adjustBillAfterCancel } = require("./billOrder");
const { buildPackStatement } = require("./ledger");
const { classifyChange, cutoffAt, nextDropDateAfter } = require("./schedule");
const { menuLabelForDate } = require("./mealPlanInput");
const { addDays, daysBetween, istInstant, isValidYmd, todayYmd } = require("./istTime");
const {
  notifyDropMissed,
  notifyDropsSkipped,
  notifySellerHoliday,
  notifySubscriptionCancelled,
  notifySubscriptionEnded,
  flushNotification,
} = require("../../utils/notifications");

const subInclude = {
  drops: { orderBy: { dropDate: "asc" } },
  billOrder: true,
  plan: { include: { listing: { select: { id: true, name: true } } } },
  buyer: {
    select: {
      id: true,
      name: true,
      flat: { select: { flatNumber: true, block: true } },
    },
  },
};

function httpError(statusCode, message, code, extra) {
  const err = new Error(message);
  err.statusCode = statusCode;
  if (code) err.code = code;
  if (extra) Object.assign(err, extra);
  return err;
}

async function attachSellerNames(db, subs) {
  const ids = [...new Set(subs.map((sub) => sub && sub.sellerId).filter(Boolean))];
  if (!ids.length) return subs;
  const users = await db.user.findMany({
    where: { id: { in: ids } },
    select: { id: true, name: true },
  });
  const byId = new Map(users.map((user) => [user.id, user]));
  for (const sub of subs) {
    if (sub) sub.seller = byId.get(sub.sellerId) || null;
  }
  return subs;
}

function planName(sub) {
  return sub.plan && sub.plan.listing && sub.plan.listing.name
    ? sub.plan.listing.name
    : "Meal plan";
}

function graceAt(dropDate) {
  return istInstant(addDays(dropDate, 2), 0);
}

function requireYmd(value, label) {
  if (!isValidYmd(value)) {
    throw httpError(400, `${label} must be YYYY-MM-DD`);
  }
  return value;
}

async function reconcileSubscription(db, subOrId, now = new Date()) {
  const id = typeof subOrId === "string" ? subOrId : subOrId && subOrId.id;
  if (!id) return null;
  let sub = await db.subscription.findUnique({ where: { id }, include: subInclude });
  if (!sub) return null;

  if (
    sub.status === "pending_payment" &&
    sub.billOrder &&
    sub.billOrder.paymentStatus === "seller_confirmed"
  ) {
    try {
      await activateSubscription(db, sub.id, now);
    } catch (err) {
      logger.warn("subscription", err.message || String(err));
    }
    sub = await db.subscription.findUnique({ where: { id }, include: subInclude });
    if (!sub) return null;
  }

  const ageMs = now.getTime() - new Date(sub.createdAt).getTime();
  if (
    sub.status === "pending_payment" &&
    ageMs > 48 * 60 * 60 * 1000 &&
    sub.billOrder &&
    sub.billOrder.paymentStatus === "pending"
  ) {
    const claimed = await db.subscription.updateMany({
      where: { id: sub.id, status: "pending_payment" },
      data: { status: "cancelled", cancelledAt: now },
    });
    if (claimed.count === 1) {
      await db.order.updateMany({
        where: { id: sub.billOrderId, status: { not: "cancelled" } },
        data: {
          status: "cancelled",
          cancelledAt: now,
          cancelReason: "Pack not paid in time",
        },
      });
      await db.subscriptionDrop.updateMany({
        where: { subscriptionId: sub.id, status: "scheduled" },
        data: { status: "cancelled", changedBy: "system" },
      });
    }
    await touchReconciled(db, sub.id, now);
    return db.subscription.findUnique({ where: { id }, include: subInclude });
  }

  if (sub.status === "active" || sub.status === "cancelled") {
    for (const drop of sub.drops) {
      if (drop.status !== "scheduled") continue;
      if (now.getTime() < graceAt(drop.dropDate).getTime()) continue;
      await db.subscriptionDrop.updateMany({
        where: { id: drop.id, status: "scheduled" },
        data: { status: "delivered", changedBy: "system", deliveredAt: now },
      });
    }
  }

  sub = await db.subscription.findUnique({ where: { id }, include: subInclude });
  if (sub && sub.status === "active") {
    const scheduled = sub.drops.filter((drop) => drop.status === "scheduled");
    if (!scheduled.length) {
      const ended = await db.subscription.updateMany({
        where: { id: sub.id, status: "active" },
        data: { status: "ended", endedAt: now },
      });
      if (ended.count === 1) {
        const unpaidAfter =
          sub.payTiming === "PAY_AFTER" &&
          sub.billOrder &&
          sub.billOrder.status !== "cancelled" &&
          sub.billOrder.paymentStatus !== "seller_confirmed";
        const fresh = { ...sub, status: "ended", endedAt: now };
        if (unpaidAfter) {
          void flushNotification(notifySubscriptionEnded(fresh, true));
        } else {
          void flushNotification(notifySubscriptionEnded(fresh, false));
        }
      }
    }
  }

  await touchReconciled(db, id, now);
  return db.subscription.findUnique({ where: { id }, include: subInclude });
}

async function touchReconciled(db, id, now) {
  await db.subscription.update({
    where: { id },
    data: { reconciledAt: now },
  });
}

async function loadPack(db, id, now) {
  await reconcileSubscription(db, id, now);
  const sub = await db.subscription.findUnique({ where: { id }, include: subInclude });
  if (!sub) throw httpError(404, "Meal plan pack not found");
  await attachSellerNames(db, [sub]);
  return sub;
}

function assertParty(sub, user) {
  if (sub.buyerId === user.id) return "buyer";
  if (sub.sellerId === user.id) return "seller";
  throw httpError(403, "Not allowed to open this meal plan pack");
}

function assertBuyer(sub, user) {
  if (sub.buyerId !== user.id) {
    throw httpError(403, "Only the buyer can change this meal plan pack");
  }
}

function assertSeller(sub, user) {
  if (sub.sellerId !== user.id) {
    throw httpError(403, "Only the seller can change this meal plan pack");
  }
}

async function appendReplacement(tx, sub, sourceDropId) {
  let last = await tx.subscriptionDrop.findFirst({
    where: { subscriptionId: sub.id },
    orderBy: { dropDate: "desc" },
  });
  let lastDate = last ? last.dropDate : sub.startDate;
  for (let attempt = 0; attempt < 2; attempt += 1) {
    const dropDate = nextDropDateAfter({
      lastDate,
      cookDays: sub.cookDays,
      cadence: sub.cadence,
    });
    try {
      return await tx.subscriptionDrop.create({
        data: {
          subscriptionId: sub.id,
          dropDate,
          status: "scheduled",
          replacementForDropId: sourceDropId,
          menuLabel: menuLabelForDate(sub.plan && sub.plan.dayMenu, dropDate),
        },
      });
    } catch (err) {
      if (err.code !== "P2002" || attempt === 1) throw err;
      last = await tx.subscriptionDrop.findFirst({
        where: { subscriptionId: sub.id },
        orderBy: { dropDate: "desc" },
      });
      lastDate = last ? last.dropDate : dropDate;
    }
  }
  return null;
}

async function skipDrop(db, user, id, body, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertBuyer(sub, user);
  if (sub.status !== "active") throw httpError(400, "This pack is not active");
  const dropDate = requireYmd(body && body.dropDate, "dropDate");
  const drop = sub.drops.find((row) => row.dropDate === dropDate);
  if (!drop || drop.status !== "scheduled") {
    throw httpError(400, "That meal cannot be skipped", "MEAL_LOCKED");
  }
  const kind = classifyChange(sub, drop, now);
  if (kind === "LOCKED") throw httpError(400, "This meal can no longer be changed", "MEAL_LOCKED");
  if (kind === "LATE" && body.confirmLate !== true) {
    throw httpError(409, "This meal is past the free skip time", "LATE_SKIP_NEEDS_CONFIRM", {
      dropDate,
      cutoffAt: cutoffAt(sub, dropDate).toISOString(),
    });
  }
  const late = kind === "LATE";
  await db.$transaction(async (tx) => {
    const claimed = await tx.subscriptionDrop.updateMany({
      where: { id: drop.id, status: "scheduled" },
      data: {
        status: late ? "skipped_late" : "skipped",
        changedBy: "buyer",
        skippedAt: now,
      },
    });
    if (claimed.count !== 1) throw httpError(409, "That meal already changed");
    if (!late) await appendReplacement(tx, sub, drop.id);
  }, PACK_TRANSACTION);
  void flushNotification(notifyDropsSkipped(sub, 1, late));
  return packDetail(await loadPack(db, id, now), now);
}

async function pausePack(db, user, id, body, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertBuyer(sub, user);
  if (sub.status !== "active") throw httpError(400, "This pack is not active");
  const fromDate = requireYmd(body && body.fromDate, "fromDate");
  const toDate = requireYmd(body && body.toDate, "toDate");
  if (fromDate > toDate) throw httpError(400, "fromDate cannot be after toDate");
  if (daysBetween(fromDate, toDate) > 60) throw httpError(400, "Pause up to 60 days");
  const matching = sub.drops.filter(
    (drop) => drop.status === "scheduled" && drop.dropDate >= fromDate && drop.dropDate <= toDate
  );
  if (!matching.length) throw httpError(400, "No meals to pause in that range", "NOTHING_TO_PAUSE");
  const late = [];
  const free = [];
  const locked = [];
  for (const drop of matching) {
    const kind = classifyChange(sub, drop, now);
    if (kind === "LATE") late.push(drop);
    else if (kind === "FREE") free.push(drop);
    else locked.push(drop);
  }
  if (late.length && body.confirmLate !== true) {
    throw httpError(409, "Some meals are past the free skip time", "LATE_SKIP_NEEDS_CONFIRM", {
      lateDates: late.map((drop) => drop.dropDate),
      freeDates: free.map((drop) => drop.dropDate),
    });
  }
  const ordered = matching.slice().sort((a, b) => a.dropDate.localeCompare(b.dropDate));
  await db.$transaction(async (tx) => {
    for (const drop of ordered) {
      const kind = classifyChange(sub, drop, now);
      if (kind === "LOCKED") continue;
      const claimed = await tx.subscriptionDrop.updateMany({
        where: { id: drop.id, status: "scheduled" },
        data: {
          status: kind === "LATE" ? "skipped_late" : "skipped",
          changedBy: "buyer",
          skippedAt: now,
        },
      });
      if (claimed.count === 1 && kind === "FREE") await appendReplacement(tx, sub, drop.id);
    }
  }, PACK_TRANSACTION);
  const skippedCount = free.length;
  const lateCount = late.length;
  if (skippedCount || lateCount) {
    void flushNotification(notifyDropsSkipped(sub, skippedCount + lateCount, lateCount > 0));
  }
  const fresh = await loadPack(db, id, now);
  return {
    ...packDetail(fresh, now),
    skipped: skippedCount,
    skippedLate: lateCount,
    locked: locked.map((drop) => drop.dropDate),
  };
}

async function unskipDrop(db, user, id, body, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertBuyer(sub, user);
  const dropDate = requireYmd(body && body.dropDate, "dropDate");
  const drop = sub.drops.find((row) => row.dropDate === dropDate);
  const replacement = drop
    ? sub.drops.find((row) => row.replacementForDropId === drop.id && row.status === "scheduled")
    : null;
  const kind = drop ? classifyChange(sub, { ...drop, status: "scheduled" }, now) : "LOCKED";
  if (!drop || drop.status !== "skipped" || kind !== "FREE" || !replacement) {
    throw httpError(400, "This skip cannot be undone", "CANNOT_UNDO");
  }
  await db.$transaction(async (tx) => {
    const claimed = await tx.subscriptionDrop.updateMany({
      where: { id: drop.id, status: "skipped" },
      data: { status: "scheduled", changedBy: "buyer", skippedAt: null },
    });
    if (claimed.count !== 1) throw httpError(400, "This skip cannot be undone", "CANNOT_UNDO");
    await tx.subscriptionDrop.deleteMany({
      where: { id: replacement.id, status: "scheduled" },
    });
  }, PACK_TRANSACTION);
  return packDetail(await loadPack(db, id, now), now);
}

function chargedMeals(drops, sellerCancel) {
  return drops.filter((drop) => {
    if (drop.status === "delivered" || drop.status === "skipped_late") return true;
    return !sellerCancel && drop.status === "scheduled";
  }).length;
}

async function cancelPack(db, user, id, body, actor, now = new Date()) {
  const sub = await loadPack(db, id, now);
  if (actor === "buyer") assertBuyer(sub, user);
  else assertSeller(sub, user);
  if (sub.status !== "pending_payment" && sub.status !== "active") {
    throw httpError(400, "This pack cannot be cancelled");
  }
  const reason = body && typeof body.reason === "string" ? body.reason.trim().slice(0, 200) : "";
  await db.$transaction(async (tx) => {
    const claimed = await tx.subscription.updateMany({
      where: { id: sub.id, status: sub.status },
      data: { status: "cancelled", cancelledBy: actor, cancelledAt: now },
    });
    if (claimed.count !== 1) throw httpError(409, "This pack already changed");
    if (sub.status === "pending_payment") {
      await tx.subscriptionDrop.updateMany({
        where: { subscriptionId: sub.id },
        data: { status: "cancelled", changedBy: actor },
      });
      await tx.order.update({
        where: { id: sub.billOrderId },
        data: {
          status: "cancelled",
          cancelledAt: now,
          cancelReason: reason || "Cancelled",
        },
      });
      return;
    }
    if (actor === "seller") {
      await tx.subscriptionDrop.updateMany({
        where: { subscriptionId: sub.id, status: "scheduled" },
        data: { status: "cancelled", changedBy: "seller" },
      });
    } else {
      for (const drop of sub.drops) {
        if (drop.status !== "scheduled") continue;
        if (classifyChange(sub, drop, now) !== "FREE") continue;
        await tx.subscriptionDrop.updateMany({
          where: { id: drop.id, status: "scheduled" },
          data: { status: "cancelled", changedBy: "buyer" },
        });
      }
    }
    const drops = await tx.subscriptionDrop.findMany({ where: { subscriptionId: sub.id } });
    await adjustBillAfterCancel(tx, {
      bill: sub.billOrder,
      chargedMeals: chargedMeals(drops, actor === "seller"),
      pricePerMeal: sub.pricePerMeal,
      now,
    });
  }, PACK_TRANSACTION);
  const fresh = await loadPack(db, id, now);
  const statement = buildPackStatement({
    subscription: fresh,
    drops: fresh.drops,
    bill: fresh.billOrder,
    now,
  });
  void flushNotification(
    notifySubscriptionCancelled(fresh, actor, statement.refundDue > 0)
  );
  return packDetail(fresh, now);
}

async function markDelivered(db, user, id, dropId, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertSeller(sub, user);
  if (sub.status === "ended") throw httpError(400, "This pack has ended");
  const drop = sub.drops.find((row) => row.id === dropId);
  if (!drop) throw httpError(404, "Meal not found");
  const today = todayYmd(now);
  if (drop.status === "missed") {
    const replacement = sub.drops.find(
      (row) => row.replacementForDropId === drop.id && row.status === "scheduled"
    );
    await db.$transaction(async (tx) => {
      const claimed = await tx.subscriptionDrop.updateMany({
        where: { id: drop.id, status: "missed" },
        data: { status: "delivered", changedBy: "seller", deliveredAt: now },
      });
      if (claimed.count !== 1) throw httpError(409, "That meal already changed");
      if (replacement) {
        await tx.subscriptionDrop.deleteMany({
          where: { id: replacement.id, status: "scheduled" },
        });
      }
    }, PACK_TRANSACTION);
    return packDetail(await loadPack(db, id, now), now);
  }
  if (drop.status !== "scheduled" || drop.dropDate > today) {
    throw httpError(400, "This meal cannot be marked delivered yet");
  }
  const claimed = await db.subscriptionDrop.updateMany({
    where: { id: drop.id, status: "scheduled" },
    data: { status: "delivered", changedBy: "seller", deliveredAt: now },
  });
  if (claimed.count !== 1) throw httpError(409, "That meal already changed");
  return packDetail(await loadPack(db, id, now), now);
}

async function markMissed(db, user, id, dropId, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertSeller(sub, user);
  if (sub.status === "ended") throw httpError(400, "This pack has ended");
  const drop = sub.drops.find((row) => row.id === dropId);
  if (!drop) throw httpError(404, "Meal not found");
  if (drop.dropDate > todayYmd(now)) throw httpError(400, "This meal is still in the future");
  if (drop.status !== "scheduled" && drop.status !== "delivered") {
    throw httpError(400, "This meal cannot be marked missed");
  }
  await db.$transaction(async (tx) => {
    const claimed = await tx.subscriptionDrop.updateMany({
      where: { id: drop.id, status: drop.status },
      data: { status: "missed", changedBy: "seller", deliveredAt: null },
    });
    if (claimed.count !== 1) throw httpError(409, "That meal already changed");
    await appendReplacement(tx, sub, drop.id);
  }, PACK_TRANSACTION);
  void flushNotification(notifyDropMissed(sub, drop.dropDate));
  return packDetail(await loadPack(db, id, now), now);
}

async function deliverToday(db, user, body, now = new Date()) {
  const today = todayYmd(now);
  const planId = body && body.planId ? String(body.planId) : null;
  const where = {
    status: "scheduled",
    dropDate: today,
    subscription: {
      sellerId: user.id,
      ...(planId ? { planId } : {}),
    },
  };
  const result = await db.subscriptionDrop.updateMany({
    where,
    data: { status: "delivered", changedBy: "seller", deliveredAt: now },
  });
  return { delivered: result.count };
}

async function sellerHoliday(db, user, planId, body, now = new Date()) {
  const plan = await db.mealPlan.findUnique({
    where: { id: planId },
    include: { listing: { select: { name: true } } },
  });
  if (!plan) throw httpError(404, "Meal plan not found");
  if (plan.sellerId !== user.id) throw httpError(403, "Not allowed to edit this meal plan");
  const fromDate = requireYmd(body && body.fromDate, "fromDate");
  const toDate = requireYmd(body && body.toDate, "toDate");
  const today = todayYmd(now);
  if (fromDate < today) throw httpError(400, "A kitchen break cannot start in the past");
  if (fromDate > toDate) throw httpError(400, "fromDate cannot be after toDate");
  if (daysBetween(fromDate, toDate) > 30) throw httpError(400, "A kitchen break can cover up to 30 days");
  const subs = await db.subscription.findMany({
    where: { planId: plan.id, status: "active" },
    include: subInclude,
  });
  let subCount = 0;
  let dropCount = 0;
  for (const sub of subs) {
    const inRange = sub.drops
      .filter((drop) => drop.status === "scheduled" && drop.dropDate >= fromDate && drop.dropDate <= toDate)
      .sort((a, b) => a.dropDate.localeCompare(b.dropDate));
    if (!inRange.length) continue;
    subCount += 1;
    await db.$transaction(async (tx) => {
      for (const drop of inRange) {
        const claimed = await tx.subscriptionDrop.updateMany({
          where: { id: drop.id, status: "scheduled" },
          data: { status: "skipped", changedBy: "seller_holiday", skippedAt: now },
        });
        if (claimed.count === 1) {
          dropCount += 1;
          await appendReplacement(tx, sub, drop.id);
        }
      }
    }, PACK_TRANSACTION);
    void flushNotification(notifySellerHoliday(sub, fromDate, toDate));
  }
  return { subscriptions: subCount, drops: dropCount };
}

function dropView(sub, drop, now) {
  const classification = drop.status === "scheduled" ? classifyChange(sub, drop, now) : "NONE";
  return {
    id: drop.id,
    dropDate: drop.dropDate,
    status: drop.status,
    changedBy: drop.changedBy,
    replacementForDropId: drop.replacementForDropId,
    menuLabel: drop.menuLabel || null,
    cutoffAt: cutoffAt(sub, drop.dropDate).toISOString(),
    classification,
    canUndo: canUndoDrop(sub, drop, now),
  };
}

function canUndoDrop(sub, drop, now) {
  if (!drop || drop.status !== "skipped") return false;
  const kind = classifyChange(sub, { ...drop, status: "scheduled" }, now);
  if (kind !== "FREE") return false;
  return (sub.drops || []).some(
    (row) => row.replacementForDropId === drop.id && row.status === "scheduled"
  );
}

function packDetail(sub, now) {
  const tomorrow = addDays(todayYmd(now), 1);
  const tomorrowDrop = sub.drops.find(
    (drop) => drop.dropDate === tomorrow && drop.status === "scheduled"
  );
  const next = sub.drops.find((drop) => drop.status === "scheduled");
  return {
    id: sub.id,
    planId: sub.planId,
    status: sub.status,
    cadence: sub.cadence,
    durationDays: sub.durationDays,
    startDate: sub.startDate,
    mealsTotal: sub.mealsTotal,
    pricePerMeal: sub.pricePerMeal,
    totalAmount: sub.totalAmount,
    payTiming: sub.payTiming,
    cookDays: sub.cookDays,
    deliveryMinute: sub.deliveryMinute,
    noticeHours: sub.noticeHours,
    fulfilmentMethod: sub.fulfilmentMethod,
    billOrderId: sub.billOrderId,
    plan: { id: sub.planId, name: planName(sub) },
    sellerName: sub.seller && sub.seller.name ? sub.seller.name : null,
    counts: {
      delivered: sub.drops.filter((drop) => drop.status === "delivered").length,
      scheduled: sub.drops.filter((drop) => drop.status === "scheduled").length,
      skipped: sub.drops.filter((drop) => drop.status === "skipped" || drop.status === "skipped_late").length,
    },
    nextDrop: next ? next.dropDate : null,
    drops: sub.drops.map((drop) => dropView(sub, drop, now)),
    bill: sub.billOrder
      ? {
          id: sub.billOrder.id,
          orderNumber: sub.billOrder.orderNumber,
          paymentStatus: sub.billOrder.paymentStatus,
          total: sub.billOrder.total,
        }
      : null,
    canSkipTomorrow: Boolean(tomorrowDrop) && classifyChange(sub, tomorrowDrop, now) === "FREE",
  };
}

async function listMine(db, user, now = new Date()) {
  const ids = await db.subscription.findMany({
    where: { buyerId: user.id },
    orderBy: { createdAt: "desc" },
    select: { id: true },
  });
  const packs = [];
  for (const row of ids) {
    const sub = await loadPack(db, row.id, now);
    packs.push(packDetail(sub, now));
  }
  return packs;
}

async function getPack(db, user, id, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertParty(sub, user);
  return packDetail(sub, now);
}

async function packStatement(db, user, id, now = new Date()) {
  const sub = await loadPack(db, id, now);
  assertParty(sub, user);
  return buildPackStatement({
    subscription: sub,
    drops: sub.drops,
    bill: sub.billOrder,
    now,
  });
}

async function kitchenSellerId(db, user, query) {
  const requested = query && query.kitchenSellerId ? String(query.kitchenSellerId).trim() : "";
  if (!requested || requested === user.id) return user.id;
  const allowed = await canViewKitchenAsOwner(db, user.id, requested);
  if (!allowed) throw httpError(403, "Not allowed to view this kitchen");
  return requested;
}

async function sellerBoard(db, user, query, now = new Date()) {
  const sellerId = await kitchenSellerId(db, user, query);
  const date = query && query.date ? requireYmd(query.date, "date") : todayYmd(now);
  const tomorrow = addDays(date, 1);
  const subs = await db.subscription.findMany({
    where: { sellerId, status: { in: ["active", "cancelled", "ended", "pending_payment"] } },
    include: subInclude,
  });
  for (const sub of subs) {
    if (["pending_payment", "active", "cancelled"].includes(sub.status)) {
      await reconcileSubscription(db, sub.id, now);
    }
  }
  const fresh = await db.subscription.findMany({
    where: { sellerId },
    include: subInclude,
  });
  const byPlan = new Map();
  for (const sub of fresh) {
    const dayDrops = sub.drops.filter((drop) => drop.dropDate === date && drop.status !== "cancelled");
    if (!dayDrops.length) continue;
    if (!byPlan.has(sub.planId)) {
      byPlan.set(sub.planId, {
        planId: sub.planId,
        name: planName(sub),
        totals: { toCook: 0, delivered: 0, skipped: 0 },
        drops: [],
      });
    }
    const bucket = byPlan.get(sub.planId);
    for (const drop of dayDrops) {
      if (drop.status === "scheduled") bucket.totals.toCook += 1;
      else if (drop.status === "delivered") bucket.totals.delivered += 1;
      else if (drop.status === "skipped" || drop.status === "skipped_late") bucket.totals.skipped += 1;
      bucket.drops.push({
        dropId: drop.id,
        subscriptionId: sub.id,
        buyerName: sub.buyer ? sub.buyer.name : null,
        flat: sub.buyer && sub.buyer.flat ? sub.buyer.flat.flatNumber : null,
        tower: sub.buyer && sub.buyer.flat ? sub.buyer.flat.block : null,
        status: drop.status,
        label: drop.menuLabel || null,
        fulfilmentMethod: sub.fulfilmentMethod,
      });
    }
  }
  const tomorrowDrops = fresh.flatMap((sub) =>
    sub.drops.filter((drop) => drop.dropDate === tomorrow && drop.status === "scheduled")
  );
  let finalAt = null;
  for (const sub of fresh) {
    const drop = sub.drops.find((row) => row.dropDate === tomorrow && row.status === "scheduled");
    if (!drop) continue;
    const at = cutoffAt(sub, tomorrow);
    if (!finalAt || at < finalAt) finalAt = at;
  }
  const paymentsToConfirm = fresh
    .filter((sub) => sub.billOrder && sub.billOrder.paymentStatus === "buyer_marked_paid")
    .map((sub) => ({
      subscriptionId: sub.id,
      orderId: sub.billOrder.id,
      buyerName: sub.buyer ? sub.buyer.name : null,
      amount: sub.billOrder.total,
      paymentStatus: sub.billOrder.paymentStatus,
    }));
  return {
    date,
    plans: Array.from(byPlan.values()),
    tomorrow: {
      toCook: tomorrowDrops.length,
      finalAt: finalAt ? finalAt.toISOString() : null,
    },
    paymentsToConfirm,
  };
}

async function listSellerPacks(db, user, query, now = new Date()) {
  const sellerId = await kitchenSellerId(db, user, query);
  const where = { sellerId };
  if (query && query.planId) where.planId = String(query.planId);
  if (query && query.status) where.status = String(query.status);
  const rows = await db.subscription.findMany({
    where,
    select: { id: true, status: true },
    orderBy: { createdAt: "desc" },
  });
  for (const row of rows) {
    if (["pending_payment", "active", "cancelled"].includes(row.status)) {
      await reconcileSubscription(db, row.id, now);
    }
  }
  const fresh = await db.subscription.findMany({
    where,
    include: subInclude,
    orderBy: { createdAt: "desc" },
  });
  await attachSellerNames(db, fresh);
  return fresh.map((sub) => ({
    ...packDetail(sub, now),
    buyerName: sub.buyer ? sub.buyer.name : null,
  }));
}

module.exports = {
  reconcileSubscription,
  skipDrop,
  pausePack,
  unskipDrop,
  cancelPack,
  markDelivered,
  markMissed,
  deliverToday,
  sellerHoliday,
  listMine,
  getPack,
  packStatement,
  sellerBoard,
  listSellerPacks,
  packDetail,
};
