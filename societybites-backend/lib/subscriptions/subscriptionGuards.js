const OPEN_STATUSES = ["pending_payment", "active"];

const MESSAGES = {
  buyer: {
    move: "You have an active meal plan. End your meal plan, or wait for it to finish, before you change your place.",
    delete:
      "You have an active meal plan. End your meal plan, or wait for it to finish, before you delete your account.",
  },
  seller: {
    move: "You have active meal plan subscribers. End their packs, or wait for them to finish, before you move your kitchen.",
    delete:
      "You have active meal plan subscribers. End their packs, or wait for them to finish, before you delete your account.",
    approve: "This seller has active meal plan subscribers. Ask them to end the packs first.",
  },
};

function httpError(statusCode, message, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  err.code = code;
  return err;
}

async function countOpenAsBuyer(db, userId) {
  return db.subscription.count({
    where: { buyerId: userId, status: { in: OPEN_STATUSES } },
  });
}

async function countOpenAsSeller(db, sellerId) {
  return db.subscription.count({
    where: { sellerId, status: { in: OPEN_STATUSES } },
  });
}

async function assertNoOpenAsBuyer(db, userId, action) {
  const open = await countOpenAsBuyer(db, userId);
  if (!open) return;
  const message = MESSAGES.buyer[action] || MESSAGES.buyer.move;
  throw httpError(409, message, "OPEN_SUBSCRIPTIONS");
}

async function assertNoOpenAsSeller(db, sellerId, action) {
  const open = await countOpenAsSeller(db, sellerId);
  if (!open) return;
  const message = MESSAGES.seller[action] || MESSAGES.seller.move;
  throw httpError(409, message, "OPEN_SUBSCRIPTIONS");
}

async function assertNoUnpaidPackBillsAsBuyer(db, userId) {
  const unpaid = await db.subscription.findFirst({
    where: {
      buyerId: userId,
      status: "ended",
      payTiming: "PAY_AFTER",
      billOrder: {
        status: { not: "cancelled" },
        paymentStatus: { not: "seller_confirmed" },
      },
    },
    select: { id: true },
  });
  if (!unpaid) return;
  throw httpError(
    409,
    "You still owe a meal plan payment. Pay it before deleting your account.",
    "UNPAID_PACK_BILL"
  );
}

module.exports = {
  OPEN_STATUSES,
  MESSAGES,
  countOpenAsBuyer,
  countOpenAsSeller,
  assertNoOpenAsBuyer,
  assertNoOpenAsSeller,
  assertNoUnpaidPackBillsAsBuyer,
};
