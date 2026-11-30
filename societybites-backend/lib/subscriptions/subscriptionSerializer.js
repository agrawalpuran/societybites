const { round2 } = require("./schedule");

function serializeSubscription(sub) {
  const drops = (sub.drops || [])
    .slice()
    .sort((left, right) => String(left.dropDate).localeCompare(String(right.dropDate)));
  const planName = sub.plan && sub.plan.listing ? sub.plan.listing.name : null;
  return {
    id: sub.id,
    planId: sub.planId,
    status: sub.status,
    cadence: sub.cadence,
    durationDays: sub.durationDays,
    startDate: sub.startDate,
    endDate: drops.length ? drops[drops.length - 1].dropDate : null,
    mealsTotal: sub.mealsTotal,
    pricePerMeal: round2(sub.pricePerMeal),
    totalAmount: round2(sub.totalAmount),
    payTiming: sub.payTiming,
    cookDays: sub.cookDays,
    deliveryMinute: sub.deliveryMinute,
    noticeHours: sub.noticeHours,
    fulfilmentMethod: sub.fulfilmentMethod,
    billOrderId: sub.billOrderId,
    ...(sub.plan
      ? { plan: { id: sub.plan.id, name: planName } }
      : {}),
    drops: drops.map((drop) => ({
      id: drop.id,
      dropDate: drop.dropDate,
      status: drop.status,
      menuLabel: drop.menuLabel || null,
    })),
  };
}

module.exports = { serializeSubscription };
