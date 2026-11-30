/**
 * Pure pack statement. Derived on read. Nothing here is stored.
 */

const { round2, classifyChange } = require("./schedule");

const COUNTED = new Set(["scheduled", "delivered", "skipped_late"]);
const CONSUMES = new Set(["delivered", "skipped_late"]);

function paymentState(paymentStatus) {
  if (paymentStatus === "seller_confirmed") return "paid";
  if (paymentStatus === "buyer_marked_paid") return "marked";
  return "due";
}

function byDate(left, right) {
  return String(left.dropDate).localeCompare(String(right.dropDate));
}

/**
 * Counted drops are scheduled, delivered, and skipped_late.
 * Each takes mealValue. The latest counted date takes
 * totalAmount - mealValue * (mealsTotal - 1) so a total that does not
 * divide evenly still sums when every bought meal is counted.
 */
function valueByDropId(drops, totalAmount, mealsTotal) {
  const mealValue = mealsTotal > 0 ? round2(totalAmount / mealsTotal) : 0;
  const counted = drops.filter((drop) => COUNTED.has(drop.status)).sort(byDate);
  const values = new Map();
  if (!counted.length) return { mealValue, values };
  const remainder = round2(totalAmount - mealValue * (mealsTotal - 1));
  const lastId = counted[counted.length - 1].id;
  for (const drop of counted) {
    values.set(drop.id, drop.id === lastId ? remainder : mealValue);
  }
  return { mealValue, values };
}

function replacementNote(drop, replacementDate) {
  if (!replacementDate) return null;
  if (drop.status !== "skipped" && drop.status !== "missed") return null;
  return `Meal added on ${replacementDate}`;
}

function buildPackStatement({ subscription, drops, bill, now }) {
  const list = Array.isArray(drops) ? drops.slice() : [];
  const totalAmount = round2(subscription.totalAmount);
  const mealsTotal = Number(subscription.mealsTotal) || 0;
  const { mealValue, values } = valueByDropId(list, totalAmount, mealsTotal);
  const replacementDateBySource = new Map();
  for (const drop of list) {
    if (drop.replacementForDropId) {
      replacementDateBySource.set(drop.replacementForDropId, drop.dropDate);
    }
  }

  const ordered = list.slice().sort(byDate);
  let balance = totalAmount;
  let consumedValue = 0;
  let scheduledCountedValue = 0;
  const entries = [];
  const counts = {
    delivered: 0,
    skippedFree: 0,
    skippedLate: 0,
    missed: 0,
    upcoming: 0,
  };

  for (const drop of ordered) {
    const mealAmount = values.has(drop.id) ? values.get(drop.id) : 0;
    let amount = 0;
    if (CONSUMES.has(drop.status)) {
      amount = round2(-mealAmount);
      consumedValue = round2(consumedValue + mealAmount);
    } else if (
      drop.status === "scheduled" &&
      (classifyChange(subscription, drop, now) === "LATE" ||
        classifyChange(subscription, drop, now) === "LOCKED")
    ) {
      scheduledCountedValue = round2(scheduledCountedValue + mealAmount);
    }
    balance = round2(balance + amount);
    if (drop.status === "delivered") counts.delivered += 1;
    else if (drop.status === "skipped") counts.skippedFree += 1;
    else if (drop.status === "skipped_late") counts.skippedLate += 1;
    else if (drop.status === "missed") counts.missed += 1;
    else if (drop.status === "scheduled") counts.upcoming += 1;
    entries.push({
      date: drop.dropDate,
      kind: drop.status,
      amount,
      balanceAfter: balance,
      note: replacementNote(drop, replacementDateBySource.get(drop.id)),
    });
  }

  const state = paymentState(bill && bill.paymentStatus);
  const paidBeforeCancel = state === "paid" || state === "marked";
  let refundDue = 0;
  if (subscription.status === "cancelled" && paidBeforeCancel) {
    const paidAmount = round2(bill.total);
    refundDue = round2(
      Math.max(0, paidAmount - consumedValue - scheduledCountedValue)
    );
  }

  return {
    subscriptionId: subscription.id,
    totalAmount,
    mealsTotal,
    mealValue,
    payment: {
      state,
      amount: round2(bill ? bill.total : 0),
      billOrderId: bill ? bill.id : null,
    },
    delivered: counts.delivered,
    skippedFree: counts.skippedFree,
    skippedLate: counts.skippedLate,
    missed: counts.missed,
    upcoming: counts.upcoming,
    consumedValue,
    balance,
    refundDue,
    entries,
  };
}

module.exports = {
  buildPackStatement,
};
