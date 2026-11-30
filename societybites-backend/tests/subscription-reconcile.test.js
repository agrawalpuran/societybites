const { runSubscriptionReconcileOnce } = require("../lib/subscriptions/subscriptionReconcileJob");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

async function main() {
  const createdAt = new Date(Date.now() - 50 * 60 * 60 * 1000);
  const state = {
    sub: {
      id: "sub-1",
      status: "pending_payment",
      createdAt,
      payTiming: "ADVANCE",
      billOrderId: "bill-1",
      startDate: "2026-12-01",
      sellerId: "seller-1",
      buyerId: "buyer-1",
      mealsTotal: 1,
      pricePerMeal: 100,
      totalAmount: 100,
      cookDays: [1, 2, 3, 4, 5, 6],
      cadence: "EVERY_DAY",
      deliveryMinute: 780,
      noticeHours: 24,
      fulfilmentMethod: "pickup",
      plan: { listing: { id: "listing-1", name: "Lunch" } },
      buyer: { id: "buyer-1", name: "Fake Buyer", flat: null },
      drops: [{ id: "drop-1", dropDate: "2026-12-01", status: "scheduled" }],
      billOrder: {
        id: "bill-1",
        paymentStatus: "pending",
        status: "accepted",
        total: 100,
      },
    },
  };
  const prisma = {
    subscription: {
      findMany: async () => [{ id: state.sub.id }],
      findUnique: async () => state.sub,
      updateMany: async ({ where, data }) => {
        if (state.sub.status !== where.status) return { count: 0 };
        Object.assign(state.sub, data);
        return { count: 1 };
      },
      update: async ({ data }) => {
        Object.assign(state.sub, data);
        return state.sub;
      },
    },
    order: {
      updateMany: async ({ data }) => {
        Object.assign(state.sub.billOrder, data);
        return { count: 1 };
      },
    },
    subscriptionDrop: {
      updateMany: async ({ data }) => {
        state.sub.drops.forEach((drop) => Object.assign(drop, data));
        return { count: state.sub.drops.length };
      },
    },
  };

  const result = await runSubscriptionReconcileOnce({
    prisma,
    now: new Date(),
    logger: { error() {}, warn() {}, info() {} },
  });
  assert(result.checked === 1, "the stale pack was visited");
  assert(state.sub.status === "cancelled", "stale unpaid pack is cancelled");
  assert(state.sub.billOrder.status === "cancelled", "stale bill is cancelled");
  assert(
    state.sub.billOrder.cancelReason === "Pack not paid in time",
    "stale bill says the pack was not paid"
  );
  assert(state.sub.drops[0].status === "cancelled", "stale drops are not left scheduled");
  assert(state.sub.reconciledAt instanceof Date, "reconcile stamps the row");

  console.log("subscription-reconcile tests passed");
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
