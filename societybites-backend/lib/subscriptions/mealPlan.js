const { normalizeAllowlistPhone } = require("../delivery/deliverySetting");
const {
  ALLOW_PAY_AFTER,
  OFF,
  ON,
  assertCanCreateSubscriptions,
  getSubscriptionsAllowlist,
  getSubscriptionsMode,
  normalizePlanPayTiming,
  sellerMayOfferPlans,
} = require("./subscriptionSetting");
const {
  assertMenuComplete,
  assertNextPlanStatus,
  parseDayMenu,
  parseMealPlanCreate,
  parseMealPlanPatch,
} = require("./mealPlanInput");

const OPEN_SUBSCRIPTION_STATUSES = ["pending_payment", "active"];
const WRITE_TRANSACTION = { maxWait: 10000, timeout: 20000 };

const planInclude = {
  listing: true,
  seller: {
    select: { id: true, name: true, phone: true, planPayTiming: true },
  },
};

function httpError(statusCode, message, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  if (code) err.code = code;
  return err;
}

function sellerRole(user) {
  return (user && user.role) || "buyer";
}

function assertSellerAccount(user) {
  if (!["seller", "super_admin"].includes(sellerRole(user))) {
    throw httpError(
      403,
      "Enable selling in Profile before creating a meal plan",
      "SELLER_REQUIRED"
    );
  }
  if (!user.societyId) {
    throw httpError(400, "You must join a society before creating a meal plan");
  }
  if (!user.upiId || !String(user.upiId).trim()) {
    throw httpError(
      400,
      "Add a UPI ID in Profile before creating a meal plan",
      "UPI_REQUIRED"
    );
  }
}

async function createAccess(user) {
  if (!["seller", "super_admin"].includes(sellerRole(user))) {
    return {
      canCreate: false,
      canCreateReason: "Enable selling in Profile before creating a meal plan",
    };
  }
  const allowed = await sellerMayOfferPlans(user && user.phone);
  if (!allowed) {
    return {
      canCreate: false,
      canCreateReason: "Meal plans are turned off for this kitchen",
    };
  }
  return { canCreate: true, canCreateReason: null };
}

async function subscriberCounts(db, planIds) {
  const counts = new Map();
  for (const id of planIds) {
    counts.set(id, { activeSubscribers: 0, pendingSubscribers: 0 });
  }
  if (planIds.length === 0) return counts;
  const rows = await db.subscription.groupBy({
    by: ["planId", "status"],
    where: {
      planId: { in: planIds },
      status: { in: OPEN_SUBSCRIPTION_STATUSES },
    },
    _count: { _all: true },
  });
  for (const row of rows) {
    const bucket = counts.get(row.planId);
    if (!bucket) continue;
    const total = row._count && row._count._all ? row._count._all : 0;
    if (row.status === "active") bucket.activeSubscribers = total;
    if (row.status === "pending_payment") bucket.pendingSubscribers = total;
  }
  return counts;
}

function serializePlan(plan, counts, { includeCounts }) {
  const listing = plan.listing || {};
  const seller = plan.seller || {};
  const activeSubscribers = counts ? counts.activeSubscribers : 0;
  const pendingSubscribers = counts ? counts.pendingSubscribers : 0;
  const seatsLeft =
    plan.maxSubscribers == null
      ? null
      : Math.max(0, plan.maxSubscribers - activeSubscribers - pendingSubscribers);
  const json = {
    id: plan.id,
    status: plan.status,
    name: listing.name,
    description: listing.description || null,
    imageUrl: listing.imageUrl || null,
    foodType: listing.foodType || null,
    pickupLocation: listing.pickupLocation || null,
    pricePerMeal: plan.pricePerMeal,
    cookDays: plan.cookDays,
    deliveryMinute: plan.deliveryMinute,
    noticeHours: plan.noticeHours,
    durationsDays: plan.durationsDays,
    cadences: plan.cadences,
    fulfilmentMethod: plan.fulfilmentMethod,
    maxSubscribers: plan.maxSubscribers == null ? null : plan.maxSubscribers,
    dayMenu: plan.dayMenu && typeof plan.dayMenu === "object" ? plan.dayMenu : {},
    sellerId: plan.sellerId,
    sellerName: seller.name || "Neighbor",
    sellerKitchenName: seller.name || "Neighbor",
    seatsLeft,
    payAfterAllowedForSeller: seller.planPayTiming === ALLOW_PAY_AFTER,
  };
  if (includeCounts) {
    json.activeSubscribers = activeSubscribers;
    json.pendingSubscribers = pendingSubscribers;
  }
  return json;
}

async function withCounts(db, plans, includeCounts) {
  const counts = await subscriberCounts(
    db,
    plans.map((plan) => plan.id)
  );
  return plans.map((plan) =>
    serializePlan(plan, counts.get(plan.id), { includeCounts })
  );
}

async function filterAllowedSellers(plans) {
  const mode = await getSubscriptionsMode();
  if (mode === OFF) return [];
  if (mode === ON) return plans;
  const allowlist = await getSubscriptionsAllowlist();
  return plans.filter((plan) => {
    const phone = normalizeAllowlistPhone(plan.seller && plan.seller.phone);
    return Boolean(phone) && allowlist.includes(phone);
  });
}

async function loadOwnedPlan(db, user, planId) {
  const plan = await db.mealPlan.findUnique({
    where: { id: planId },
    include: planInclude,
  });
  if (!plan) throw httpError(404, "Meal plan not found");
  if (plan.sellerId !== user.id) {
    throw httpError(403, "Not allowed to edit this meal plan");
  }
  return plan;
}

async function listMyMealPlans(db, user) {
  const access = await createAccess(user);
  const plans = await db.mealPlan.findMany({
    where: { sellerId: user.id },
    include: planInclude,
    orderBy: { createdAt: "desc" },
  });
  return {
    canCreate: access.canCreate,
    canCreateReason: access.canCreateReason,
    planPayTiming: normalizePlanPayTiming(user.planPayTiming),
    plans: await withCounts(db, plans, true),
  };
}

async function browseMealPlans(db, user, sellerId) {
  if (!user.societyId) return [];
  const mode = await getSubscriptionsMode();
  if (mode === OFF) return [];
  const where = {
    status: "open",
    societyId: user.societyId,
  };
  if (sellerId) where.sellerId = String(sellerId);
  const plans = await db.mealPlan.findMany({
    where,
    include: planInclude,
    orderBy: { createdAt: "desc" },
  });
  const visible = await filterAllowedSellers(plans);
  return withCounts(db, visible, false);
}

async function getMealPlan(db, user, planId) {
  const plan = await db.mealPlan.findUnique({
    where: { id: planId },
    include: planInclude,
  });
  if (!plan) throw httpError(404, "Meal plan not found");
  const isSeller = plan.sellerId === user.id;
  if (!isSeller && (!user.societyId || plan.societyId !== user.societyId)) {
    throw httpError(404, "Meal plan not found");
  }
  const [json] = await withCounts(db, [plan], false);
  return json;
}

async function createMealPlan(db, user, body) {
  assertSellerAccount(user);
  await assertCanCreateSubscriptions(user);
  const parsed = parseMealPlanCreate(body);
  const created = await db.$transaction(async (tx) => {
    const listing = await tx.listing.create({
      data: {
        ...parsed.listing,
        sellerId: user.id,
        societyId: user.societyId,
      },
    });
    return tx.mealPlan.create({
      data: {
        ...parsed.plan,
        listingId: listing.id,
        sellerId: user.id,
        societyId: user.societyId,
      },
      include: planInclude,
    });
  }, WRITE_TRANSACTION);
  return serializePlan(
    created,
    { activeSubscribers: 0, pendingSubscribers: 0 },
    { includeCounts: true }
  );
}

async function updateMealPlan(db, user, planId, body) {
  const existing = await loadOwnedPlan(db, user, planId);
  const parsed = parseMealPlanPatch(body);
  if (!parsed.changed && !parsed.plan.dayMenu && !parsed.plan.cookDays) {
    throw httpError(400, "No changes to save");
  }
  const cookDays = parsed.plan.cookDays || existing.cookDays;
  const menuTouched = Object.prototype.hasOwnProperty.call(parsed.plan, "dayMenu") || parsed.plan.cookDays;
  if (menuTouched) {
    const source = Object.prototype.hasOwnProperty.call(parsed.plan, "dayMenu")
      ? parsed.plan.dayMenu
      : existing.dayMenu;
    parsed.plan.dayMenu = parseDayMenu(source, cookDays);
    if (existing.status === "open") assertMenuComplete(cookDays, parsed.plan.dayMenu);
  }
  const updated = await db.$transaction(async (tx) => {
    if (Object.keys(parsed.listing).length > 0) {
      await tx.listing.update({
        where: { id: existing.listingId },
        data: parsed.listing,
      });
    }
    return tx.mealPlan.update({
      where: { id: existing.id },
      data: parsed.plan,
      include: planInclude,
    });
  }, WRITE_TRANSACTION);
  const [json] = await withCounts(db, [updated], true);
  return json;
}

async function setMealPlanStatus(db, user, planId, body) {
  const existing = await loadOwnedPlan(db, user, planId);
  const next = assertNextPlanStatus(existing.status, body && body.status);
  if (next === "open" && existing.status !== "open") {
    await assertCanCreateSubscriptions(user);
    assertMenuComplete(existing.cookDays, existing.dayMenu);
  }
  const plan =
    next === existing.status
      ? existing
      : await db.mealPlan.update({
          where: { id: existing.id },
          data: { status: next },
          include: planInclude,
        });
  const [json] = await withCounts(db, [plan], true);
  return json;
}

module.exports = {
  browseMealPlans,
  createMealPlan,
  getMealPlan,
  listMyMealPlans,
  setMealPlanStatus,
  updateMealPlan,
};
