const { istInstant } = require("../lib/subscriptions/istTime");
const {
  generateDropDates,
  nextDropDateAfter,
  classifyChange,
} = require("../lib/subscriptions/schedule");
const { buildPackStatement } = require("../lib/subscriptions/ledger");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

const COOK_MON_SAT = [1, 2, 3, 4, 5, 6];
const SUB = {
  id: "sub-b",
  status: "active",
  totalAmount: 600,
  mealsTotal: 6,
  deliveryMinute: 13 * 60,
  noticeHours: 24,
};

function drop(id, dropDate, status, replacementForDropId) {
  return { id, dropDate, status, replacementForDropId: replacementForDropId || null };
}

function main() {
  const created = generateDropDates({
    startDate: "2026-12-07",
    durationDays: 7,
    cookDays: COOK_MON_SAT,
    cadence: "EVERY_DAY",
  });
  assert(
    created.join(",") === "2026-12-07,2026-12-08,2026-12-09,2026-12-10,2026-12-11,2026-12-12",
    `created ${created.join(",")}`
  );

  const skipNow = istInstant("2026-12-07", 20 * 60);
  const dec9 = { dropDate: "2026-12-09", status: "scheduled" };
  assert(classifyChange(SUB, dec9, skipNow) === "FREE", "Dec 9 skip on Dec 7 20:00 is free");
  const after12 = nextDropDateAfter({
    lastDate: "2026-12-12",
    cookDays: COOK_MON_SAT,
    cadence: "EVERY_DAY",
  });
  assert(after12 === "2026-12-14", "replacement after Dec 12 is Dec 14");

  const lateNow = istInstant("2026-12-09", 15 * 60);
  const dec10 = { dropDate: "2026-12-10", status: "scheduled" };
  assert(classifyChange(SUB, dec10, lateNow) === "LATE", "Dec 10 skip on Dec 9 15:00 is late");

  const after14 = nextDropDateAfter({
    lastDate: "2026-12-14",
    cookDays: COOK_MON_SAT,
    cadence: "EVERY_DAY",
  });
  assert(after14 === "2026-12-15", "replacement after Dec 14 is Dec 15");

  const finalDrops = [
    drop("d7", "2026-12-07", "delivered"),
    drop("d8", "2026-12-08", "delivered"),
    drop("d9", "2026-12-09", "skipped"),
    drop("d10", "2026-12-10", "skipped_late"),
    drop("d11", "2026-12-11", "missed"),
    drop("d12", "2026-12-12", "delivered"),
    drop("d14", "2026-12-14", "delivered", "d9"),
    drop("d15", "2026-12-15", "delivered", "d11"),
  ];
  const statement = buildPackStatement({
    subscription: SUB,
    drops: finalDrops,
    bill: { id: "bill-b", total: 600, paymentStatus: "seller_confirmed" },
    now: istInstant("2026-12-15", 18 * 60),
  });

  assert(statement.mealsTotal === 6 && statement.mealValue === 100, "six meals at 100");
  assert(statement.totalAmount === 600, "pack total");
  assert(statement.payment.state === "paid" && statement.payment.amount === 600, "paid");
  assert(statement.payment.billOrderId === "bill-b", "bill id");
  assert(statement.delivered === 5, `delivered ${statement.delivered}`);
  assert(statement.skippedFree === 1, "one free skip");
  assert(statement.skippedLate === 1, "one late skip");
  assert(statement.missed === 1, "one missed");
  assert(statement.upcoming === 0, "nothing upcoming");
  assert(statement.consumedValue === 600, `consumed ${statement.consumedValue}`);
  assert(statement.balance === 0, `balance ${statement.balance}`);
  assert(statement.refundDue === 0, "active pack has no refund");
  assert(
    statement.entries.map((entry) => entry.balanceAfter).join(",") ===
      "500,400,400,300,300,200,100,0",
    `balances ${statement.entries.map((entry) => entry.balanceAfter).join(",")}`
  );
  assert(
    statement.entries.map((entry) => `${entry.date}:${entry.kind}:${entry.amount}`).join("|") ===
      "2026-12-07:delivered:-100|2026-12-08:delivered:-100|2026-12-09:skipped:0|2026-12-10:skipped_late:-100|2026-12-11:missed:0|2026-12-12:delivered:-100|2026-12-14:delivered:-100|2026-12-15:delivered:-100",
    "final drop rows"
  );
  const skipped = statement.entries.find((entry) => entry.date === "2026-12-09");
  const missed = statement.entries.find((entry) => entry.date === "2026-12-11");
  assert(skipped.note === "Meal added on 2026-12-14", skipped.note);
  assert(missed.note === "Meal added on 2026-12-15", missed.note);
  assert(statement.entries.find((entry) => entry.date === "2026-12-10").note === null, "late skip note");

  const uneven = buildPackStatement({
    subscription: {
      id: "sub-r",
      status: "active",
      totalAmount: 100,
      mealsTotal: 3,
      deliveryMinute: 13 * 60,
      noticeHours: 24,
    },
    drops: [
      drop("a", "2026-12-07", "delivered"),
      drop("b", "2026-12-08", "delivered"),
      drop("c", "2026-12-09", "delivered"),
    ],
    bill: { id: "bill-r", total: 100, paymentStatus: "seller_confirmed" },
    now: istInstant("2026-12-09", 18 * 60),
  });
  assert(uneven.mealValue === 33.33, `meal value ${uneven.mealValue}`);
  assert(
    uneven.entries.map((entry) => entry.amount).join(",") === "-33.33,-33.33,-33.34",
    `rounding amounts ${uneven.entries.map((entry) => entry.amount).join(",")}`
  );
  assert(
    uneven.entries.map((entry) => entry.balanceAfter).join(",") === "66.67,33.34,0",
    `rounding balances ${uneven.entries.map((entry) => entry.balanceAfter).join(",")}`
  );
  assert(uneven.consumedValue === 100 && uneven.balance === 0, "rounding sums to the pack");

  const cancelDrops = [
    drop("c7", "2026-12-07", "delivered"),
    drop("c8", "2026-12-08", "delivered"),
    drop("c9", "2026-12-09", "cancelled"),
    drop("c10", "2026-12-10", "scheduled"),
    drop("c11", "2026-12-11", "cancelled"),
    drop("c12", "2026-12-12", "cancelled"),
  ];
  const cancelNow = istInstant("2026-12-10", 15 * 60);
  const paidCancel = buildPackStatement({
    subscription: { ...SUB, id: "sub-c", status: "cancelled" },
    drops: cancelDrops,
    bill: { id: "bill-c", total: 600, paymentStatus: "seller_confirmed" },
    now: cancelNow,
  });
  assert(paidCancel.consumedValue === 200, `paid consumed ${paidCancel.consumedValue}`);
  assert(paidCancel.refundDue === 300, `refund ${paidCancel.refundDue}`);
  assert(paidCancel.payment.state === "paid", "advance was paid");

  const unpaidCancel = buildPackStatement({
    subscription: { ...SUB, id: "sub-u", status: "cancelled" },
    drops: cancelDrops,
    bill: { id: "bill-u", total: 300, paymentStatus: "pending" },
    now: cancelNow,
  });
  assert(unpaidCancel.refundDue === 0, "unpaid cancel refunds nothing");
  assert(unpaidCancel.payment.state === "due", "bill still due");
  assert(unpaidCancel.payment.amount === 300, "bill matches 3 charged meals");
  assert(unpaidCancel.delivered + unpaidCancel.upcoming === 3, "two delivered plus one still scheduled");

  console.log("subscription-ledger tests passed");
}

main();
