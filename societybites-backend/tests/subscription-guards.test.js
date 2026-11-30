const {
  OPEN_STATUSES,
  MESSAGES,
  assertNoOpenAsBuyer,
  assertNoOpenAsSeller,
  assertNoUnpaidPackBillsAsBuyer,
} = require("../lib/subscriptions/subscriptionGuards");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

function fakeDb({ open = 0, unpaid = null } = {}) {
  const calls = [];
  return {
    calls,
    subscription: {
      count: async ({ where }) => {
        calls.push(where);
        return open;
      },
      findFirst: async ({ where }) => {
        calls.push(where);
        return unpaid;
      },
    },
  };
}

async function expectThrow(fn, code) {
  try {
    await fn();
  } catch (err) {
    assert(err.statusCode === 409, `status ${err.statusCode}`);
    assert(err.code === code, `code ${err.code}`);
    return err;
  }
  throw new Error(`expected ${code}`);
}

async function main() {
  assert(
    OPEN_STATUSES.includes("pending_payment") && OPEN_STATUSES.includes("active"),
    "open statuses"
  );
  assert(!OPEN_STATUSES.includes("ended") && !OPEN_STATUSES.includes("cancelled"), "closed statuses");

  const buyerOpen = fakeDb({ open: 1 });
  const buyerErr = await expectThrow(
    () => assertNoOpenAsBuyer(buyerOpen, "buyer-1", "move"),
    "OPEN_SUBSCRIPTIONS"
  );
  assert(buyerErr.message === MESSAGES.buyer.move, "buyer move message");
  assert(
    buyerOpen.calls[0].status.in.includes("pending_payment") &&
      buyerOpen.calls[0].status.in.includes("active") &&
      !buyerOpen.calls[0].status.in.includes("ended"),
    "buyer count where"
  );
  const buyerDelete = await expectThrow(
    () => assertNoOpenAsBuyer(fakeDb({ open: 1 }), "buyer-1", "delete"),
    "OPEN_SUBSCRIPTIONS"
  );
  assert(buyerDelete.message === MESSAGES.buyer.delete, "buyer delete message");
  await assertNoOpenAsBuyer(fakeDb({ open: 0 }), "buyer-1", "move");

  const sellerMove = await expectThrow(
    () => assertNoOpenAsSeller(fakeDb({ open: 2 }), "seller-1", "move"),
    "OPEN_SUBSCRIPTIONS"
  );
  assert(sellerMove.message === MESSAGES.seller.move, "seller move message");
  const sellerDelete = await expectThrow(
    () => assertNoOpenAsSeller(fakeDb({ open: 1 }), "seller-1", "delete"),
    "OPEN_SUBSCRIPTIONS"
  );
  assert(sellerDelete.message === MESSAGES.seller.delete, "seller delete message");
  const sellerApprove = await expectThrow(
    () => assertNoOpenAsSeller(fakeDb({ open: 1 }), "seller-1", "approve"),
    "OPEN_SUBSCRIPTIONS"
  );
  assert(sellerApprove.message === MESSAGES.seller.approve, "seller approve message");
  await assertNoOpenAsSeller(fakeDb({ open: 0 }), "seller-1", "delete");

  const unpaid = await expectThrow(
    () => assertNoUnpaidPackBillsAsBuyer(fakeDb({ unpaid: { id: "pack" } }), "buyer-1"),
    "UNPAID_PACK_BILL"
  );
  assert(
    unpaid.message === "You still owe a meal plan payment. Pay it before deleting your account.",
    "unpaid message"
  );
  const unpaidDb = fakeDb({ unpaid: { id: "pack" } });
  await expectThrow(() => assertNoUnpaidPackBillsAsBuyer(unpaidDb, "buyer-1"), "UNPAID_PACK_BILL");
  const where = unpaidDb.calls[0];
  assert(where.status === "ended", "unpaid status");
  assert(where.payTiming === "PAY_AFTER", "unpaid timing");
  assert(where.billOrder.status.not === "cancelled", "unpaid bill not cancelled");
  assert(where.billOrder.paymentStatus.not === "seller_confirmed", "unpaid bill not confirmed");
  await assertNoUnpaidPackBillsAsBuyer(fakeDb({ unpaid: null }), "buyer-1");

  console.log("subscription-guards tests passed");
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
