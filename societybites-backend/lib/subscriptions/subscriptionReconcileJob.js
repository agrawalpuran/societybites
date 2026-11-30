const { reconcileSubscription } = require("./subscriptionActions");

const DEFAULT_INTERVAL_MS = 15 * 60 * 1000;
const DEFAULT_BATCH = 100;

function readInterval() {
  const raw = Number(process.env.SUBSCRIPTION_RECONCILE_INTERVAL_MS);
  if (!Number.isFinite(raw) || raw < 60000) return DEFAULT_INTERVAL_MS;
  return raw;
}

function readBatch(override) {
  const raw = override == null ? Number(process.env.SUBSCRIPTION_RECONCILE_BATCH_SIZE) : Number(override);
  if (!Number.isFinite(raw)) return DEFAULT_BATCH;
  return Math.min(500, Math.max(1, Math.floor(raw)));
}

function jobDisabled() {
  return process.env.NODE_ENV === "test" || process.env.SUBSCRIPTION_RECONCILE_DISABLED === "true";
}

async function runSubscriptionReconcileOnce({ prisma, now = new Date(), batchSize, logger } = {}) {
  if (!prisma) throw new Error("prisma is required");
  const log = logger || require("../logger");
  const take = readBatch(batchSize);
  const rows = await prisma.subscription.findMany({
    where: { status: { in: ["pending_payment", "active", "cancelled"] } },
    orderBy: { reconciledAt: { sort: "asc", nulls: "first" } },
    take,
    select: { id: true },
  });
  for (const row of rows) {
    try {
      await reconcileSubscription(prisma, row.id, now);
    } catch (err) {
      log.error("subscription", err.message || String(err), { subscriptionId: row.id });
    }
  }
  return { checked: rows.length };
}

function startSubscriptionReconcileJob({ prisma, intervalMs, batchSize, logger } = {}) {
  if (jobDisabled()) return null;
  const log = logger || require("../logger");
  const wait = intervalMs || readInterval();
  const timer = setInterval(() => {
    runSubscriptionReconcileOnce({ prisma, batchSize, logger: log }).catch((err) => {
      log.error("subscription", err.message || String(err));
    });
  }, wait);
  if (typeof timer.unref === "function") timer.unref();
  return timer;
}

module.exports = {
  runSubscriptionReconcileOnce,
  startSubscriptionReconcileJob,
};
