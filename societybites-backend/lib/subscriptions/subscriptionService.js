const { assertSellerCanReceiveOrders } = require("../fssaiCompliance");
const {
  ALLOW_PAY_AFTER,
  assertCanCreateSubscriptions,
} = require("./subscriptionSetting");
const {
  cutoffAt,
  generateDropDates,
  nextDropDateAfter,
  round2,
} = require("./schedule");
const { addDays, daysBetween, todayYmd } = require("./istTime");
const { createSubscriptionBill } = require("./billOrder");
const { serializeSubscription } = require("./subscriptionSerializer");
const { menuForDates, menuLabelForDate } = require("./mealPlanInput");
const {
  notifySubscriptionActivated,
  notifySubscriptionStarted,
  flushNotification,
} = require("../../utils/notifications");

const OPEN_STATUSES = ["pending_payment", "active"];
const MAX_START_AHEAD_DAYS = 30;
const PACK_TRANSACTION = { maxWait: 10000, timeout: 20000 };

const planInclude = {
  listing: { select: { id: true, name: true } },
  seller: {
    select: {
      id: true,
      name: true,
      phone: true,
      upiId: true,
      planPayTiming: true,
    },
  },
};

function httpError(statusCode, message, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  if (code) err.code = code;
  return err;
}

function isAlreadySubscribed(err) {
  if (!err || err.code !== "P2002") return false;
  const blob = `${err.message || ""} ${JSON.stringify(err.meta || {})}`;
  if (blob.includes("orderNumber")) return false;
  return blob.includes("Subscription") || blob.includes("buyerId") || blob.includes("planId");
}

function packTerms(source) {
  return {
    cookDays: source.cookDays,
    deliveryMinute: source.deliveryMinute,
    noticeHours: source.noticeHours,
    durationDays: source.durationDays,
    cadence: source.cadence,
  };
}

function datesForPaidCount(terms, startDate, mealsTotal) {
  const dates = generateDropDates({
    startDate,
    durationDays: terms.durationDays,
    cookDays: terms.cookDays,
    cadence: terms.cadence,
  });
  while (dates.length < mealsTotal) {
    dates.push(
      nextDropDateAfter({
        lastDate: dates[dates.length - 1],
        cookDays: terms.cookDays,
        cadence: terms.cadence,
      })
    );
  }
  if (dates.length > mealsTotal) return dates.slice(0, mealsTotal);
  return dates;
}

function earliestOpenStart(terms, now) {
  const today = todayYmd(now);
  const limit = addDays(today, MAX_START_AHEAD_DAYS);
  for (let ymd = today; ymd <= limit; ymd = addDays(ymd, 1)) {
    let dates;
    try {
      dates = generateDropDates({
        startDate: ymd,
        durationDays: terms.durationDays,
        cookDays: terms.cookDays,
        cadence: terms.cadence,
      });
    } catch (err) {
      if (err.code === "NO_MEALS_IN_PACK") continue;
      throw err;
    }
    const cutoff = cutoffAt(terms, dates[0]);
    if (now.getTime() < cutoff.getTime()) return ymd;
  }
  return null;
}

function readChoice(plan, body) {
  const cadence = body && body.cadence;
  const durationDays = body && body.durationDays;
  const startDate = body && body.startDate;
  if (!plan.cadences.includes(cadence)) {
    throw httpError(400, "This plan does not offer that cadence.");
  }
  if (!Number.isInteger(durationDays) || !plan.durationsDays.includes(durationDays)) {
    throw httpError(400, "This plan does not offer that pack length.");
  }
  if (typeof startDate !== "string") {
    throw httpError(400, "startDate must be YYYY-MM-DD", "INVALID_START_DATE");
  }
  return { cadence, durationDays, startDate };
}

async function buyerCanPayAfter(db, buyerId, seller) {
  if (!seller || seller.planPayTiming !== ALLOW_PAY_AFTER) return false;
  const [paidEnded, unpaid] = await Promise.all([
    db.subscription.findFirst({
      where: {
        buyerId,
        sellerId: seller.id,
        status: "ended",
        billOrder: { paymentStatus: "seller_confirmed" },
      },
      select: { id: true },
    }),
    db.subscription.findFirst({
      where: {
        buyerId,
        sellerId: seller.id,
        billOrder: {
          status: { not: "cancelled" },
          paymentStatus: { not: "seller_confirmed" },
        },
      },
      select: { id: true },
    }),
  ]);
  return Boolean(paidEnded) && !unpaid;
}

async function loadVisiblePlan(db, buyer, planId) {
  const plan = await db.mealPlan.findUnique({
    where: { id: planId },
    include: planInclude,
  });
  if (!plan || !buyer.societyId || buyer.societyId !== plan.societyId) {
    throw httpError(404, "Meal plan not found");
  }
  if (buyer.id === plan.sellerId) {
    throw httpError(403, "You cannot subscribe to your own meal plan.");
  }
  return plan;
}

async function preparePack(db, buyer, planId, body, now) {
  const plan = await loadVisiblePlan(db, buyer, planId);
  await assertCanCreateSubscriptions(plan.seller);
  if (plan.status !== "open") {
    throw httpError(400, "This meal plan is not open.", "PLAN_NOT_OPEN");
  }
  if (!plan.seller.upiId || !String(plan.seller.upiId).trim()) {
    throw httpError(
      400,
      "Add a UPI ID in Profile before creating a meal plan",
      "UPI_REQUIRED"
    );
  }
  await assertSellerCanReceiveOrders(plan.sellerId);

  const choice = readChoice(plan, body || {});
  const today = todayYmd(now);
  if (choice.startDate < today) {
    throw httpError(400, "startDate cannot be in the past.", "INVALID_START_DATE");
  }
  if (daysBetween(today, choice.startDate) > MAX_START_AHEAD_DAYS) {
    throw httpError(400, "startDate cannot be more than 30 days ahead.", "INVALID_START_DATE");
  }

  const terms = {
    cookDays: plan.cookDays,
    deliveryMinute: plan.deliveryMinute,
    noticeHours: plan.noticeHours,
    durationDays: choice.durationDays,
    cadence: choice.cadence,
  };
  const dropDates = generateDropDates({
    startDate: choice.startDate,
    durationDays: choice.durationDays,
    cookDays: plan.cookDays,
    cadence: choice.cadence,
  });
  const firstCutoff = cutoffAt(terms, dropDates[0]);
  if (now.getTime() >= firstCutoff.getTime()) {
    const earliest = earliestOpenStart(terms, now);
    const when = earliest ? ` The earliest start date is ${earliest}.` : "";
    throw httpError(
      400,
      `The first meal's skip cutoff has already passed.${when}`,
      "START_TOO_SOON"
    );
  }

  if (plan.maxSubscribers != null) {
    const open = await db.subscription.count({
      where: { planId: plan.id, status: { in: OPEN_STATUSES } },
    });
    if (open >= plan.maxSubscribers) {
      throw httpError(409, "This meal plan is full.", "PLAN_FULL");
    }
  }

  const mealsTotal = dropDates.length;
  const totalAmount = round2(mealsTotal * plan.pricePerMeal);
  const canPayAfter = await buyerCanPayAfter(db, buyer.id, plan.seller);
  return {
    plan,
    terms,
    choice,
    dropDates,
    firstCutoff,
    mealsTotal,
    totalAmount,
    canPayAfter,
    mealValue: round2(totalAmount / mealsTotal),
  };
}

async function quoteMealPlan(db, buyer, planId, body, now = new Date()) {
  const pack = await preparePack(db, buyer, planId, body, now);
  return {
    mealsTotal: pack.mealsTotal,
    totalAmount: pack.totalAmount,
    mealValue: pack.mealValue,
    dropDates: pack.dropDates,
    menu: menuForDates(pack.dropDates, pack.plan.dayMenu),
    firstCutoffAt: pack.firstCutoff.toISOString(),
    endDate: pack.dropDates[pack.dropDates.length - 1],
    canPayAfter: pack.canPayAfter,
  };
}

function readPayTiming(body) {
  const payTiming = body && body.payTiming;
  if (payTiming !== "ADVANCE" && payTiming !== "PAY_AFTER") {
    throw httpError(400, "payTiming must be ADVANCE or PAY_AFTER.");
  }
  return payTiming;
}

async function subscribeToMealPlan(db, buyer, planId, body, now = new Date()) {
  const payTiming = readPayTiming(body);
  const pack = await preparePack(db, buyer, planId, body, now);
  if (payTiming === "PAY_AFTER" && !pack.canPayAfter) {
    throw httpError(400, "Pay after is not available for this pack.", "PAY_AFTER_NOT_ALLOWED");
  }

  let created = null;
  for (let attempt = 0; attempt < 2; attempt += 1) {
    try {
      created = await db.$transaction(async (tx) => {
        if (pack.plan.maxSubscribers != null) {
          const open = await tx.subscription.count({
            where: { planId: pack.plan.id, status: { in: OPEN_STATUSES } },
          });
          if (open >= pack.plan.maxSubscribers) {
            throw httpError(409, "This meal plan is full.", "PLAN_FULL");
          }
        }
        const bill = await createSubscriptionBill(tx, {
          now,
          buyerId: buyer.id,
          societyId: pack.plan.societyId,
          fulfilmentMethod: pack.plan.fulfilmentMethod,
          mealsTotal: pack.mealsTotal,
          cadence: pack.choice.cadence,
          totalAmount: pack.totalAmount,
          listingId: pack.plan.listingId,
          pricePerMeal: pack.plan.pricePerMeal,
        });
        return tx.subscription.create({
          data: {
            planId: pack.plan.id,
            buyerId: buyer.id,
            sellerId: pack.plan.sellerId,
            societyId: pack.plan.societyId,
            status: payTiming === "PAY_AFTER" ? "active" : "pending_payment",
            cadence: pack.choice.cadence,
            durationDays: pack.choice.durationDays,
            startDate: pack.choice.startDate,
            mealsTotal: pack.mealsTotal,
            pricePerMeal: pack.plan.pricePerMeal,
            totalAmount: pack.totalAmount,
            payTiming,
            cookDays: pack.plan.cookDays,
            deliveryMinute: pack.plan.deliveryMinute,
            noticeHours: pack.plan.noticeHours,
            fulfilmentMethod: pack.plan.fulfilmentMethod,
            billOrderId: bill.id,
            drops: {
              create: pack.dropDates.map((dropDate) => ({
                dropDate,
                status: "scheduled",
                menuLabel: menuLabelForDate(pack.plan.dayMenu, dropDate),
              })),
            },
          },
          include: {
            drops: { orderBy: { dropDate: "asc" } },
            plan: { include: { listing: { select: { name: true } } } },
          },
        });
      }, PACK_TRANSACTION);
      break;
    } catch (err) {
      if (isAlreadySubscribed(err)) {
        throw httpError(
          409,
          "You already have a pack on this meal plan.",
          "ALREADY_SUBSCRIBED"
        );
      }
      if (err.code === "P2002" && attempt === 0) continue;
      throw err;
    }
  }

  void flushNotification(
    notifySubscriptionStarted(created, created.plan, buyer)
  );
  return serializeSubscription(created);
}

async function activateSubscription(db, subId, now = new Date()) {
  const sub = await db.subscription.findUnique({
    where: { id: subId },
    include: { drops: { orderBy: { dropDate: "asc" } } },
  });
  if (!sub || sub.status !== "pending_payment") return sub;

  let startDate = sub.startDate;
  let replacement = null;
  const first = sub.drops[0];
  if (first && now.getTime() >= cutoffAt(sub, first.dropDate).getTime()) {
    const terms = packTerms(sub);
    const nextStart = earliestOpenStart(terms, now);
    if (!nextStart) {
      throw httpError(
        400,
        "The first meal's skip cutoff has already passed.",
        "START_TOO_SOON"
      );
    }
    startDate = nextStart;
    replacement = datesForPaidCount(terms, startDate, sub.mealsTotal);
  }

  const planMenu = replacement
    ? await db.mealPlan.findUnique({
        where: { id: sub.planId },
        select: { dayMenu: true },
      })
    : null;

  let activated = null;
  if (!replacement) {
    const claimed = await db.subscription.updateMany({
      where: { id: sub.id, status: "pending_payment" },
      data: { status: "active", startDate },
    });
    if (claimed.count !== 1) return null;
    activated = { ...sub, status: "active", startDate };
  } else {
    activated = await db.$transaction(async (tx) => {
      const claimed = await tx.subscription.updateMany({
        where: { id: sub.id, status: "pending_payment" },
        data: { status: "active", startDate },
      });
      if (claimed.count !== 1) return null;
      await tx.subscriptionDrop.deleteMany({ where: { subscriptionId: sub.id } });
      await tx.subscriptionDrop.createMany({
        data: replacement.map((dropDate) => ({
          subscriptionId: sub.id,
          dropDate,
          status: "scheduled",
          menuLabel: menuLabelForDate(planMenu && planMenu.dayMenu, dropDate),
        })),
      });
      return tx.subscription.findUnique({
        where: { id: sub.id },
        include: { drops: { orderBy: { dropDate: "asc" } } },
      });
    }, PACK_TRANSACTION);
  }

  if (!activated) return null;
  const firstMeal = activated.drops[0] ? activated.drops[0].dropDate : activated.startDate;
  void flushNotification(notifySubscriptionActivated(activated, firstMeal));
  return activated;
}

async function onSubscriptionBillPaid(db, order, now = new Date()) {
  if (!order || order.type !== "subscription_pack") return;
  const sub = await db.subscription.findUnique({
    where: { billOrderId: order.id },
    select: { id: true, status: true },
  });
  if (!sub || sub.status !== "pending_payment") return;
  await activateSubscription(db, sub.id, now);
}

module.exports = {
  PACK_TRANSACTION,
  quoteMealPlan,
  subscribeToMealPlan,
  activateSubscription,
  onSubscriptionBillPaid,
  earliestOpenStart,
};
