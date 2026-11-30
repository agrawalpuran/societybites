const { generateOrderNumber } = require("../../utils/orderNumber");
const { DIRECT_UPI } = require("../payments/providers");
const { round2 } = require("./schedule");

const CADENCE_LABEL = {
  EVERY_DAY: "every day",
  EVERY_2ND_DAY: "every 2nd day",
  EVERY_3RD_DAY: "every 3rd day",
};

function fulfilmentNotes(mealsTotal, cadence) {
  const howOften = CADENCE_LABEL[cadence] || "on the plan schedule";
  const meals = mealsTotal === 1 ? "1 meal" : `${mealsTotal} meals`;
  return `Meal plan: ${meals}, ${howOften}`;
}

/**
 * Pack bill inside the subscribe transaction. Does not call POST /orders.
 */
async function createSubscriptionBill(tx, bill) {
  const now = bill.now instanceof Date ? bill.now : new Date();
  return tx.order.create({
    data: {
      orderNumber: generateOrderNumber(),
      buyerId: bill.buyerId,
      societyId: bill.societyId,
      type: "subscription_pack",
      status: "accepted",
      acceptedAt: now,
      paymentMethod: "upi",
      paymentStatus: "pending",
      paymentProvider: DIRECT_UPI,
      fulfilmentMethod: bill.fulfilmentMethod,
      fulfilmentNotes: fulfilmentNotes(bill.mealsTotal, bill.cadence),
      deliveryCharge: 0,
      communityFee: 0,
      subtotal: bill.totalAmount,
      total: bill.totalAmount,
      items: {
        create: [
          {
            listingId: bill.listingId,
            quantity: bill.mealsTotal,
            unitPrice: bill.pricePerMeal,
          },
        ],
      },
    },
  });
}

/**
 * Unpaid bills only, including pay-after. Paid bills are left for the statement.
 */
async function adjustBillAfterCancel(tx, { bill, chargedMeals, pricePerMeal, now }) {
  if (!bill || bill.paymentStatus !== "pending") return bill;
  const when = now instanceof Date ? now : new Date();
  if (!chargedMeals) {
    return tx.order.update({
      where: { id: bill.id },
      data: {
        status: "cancelled",
        cancelledAt: when,
        cancelReason: bill.cancelReason || "Cancelled",
      },
    });
  }
  const total = round2(chargedMeals * pricePerMeal);
  const item = await tx.orderItem.findFirst({ where: { orderId: bill.id } });
  if (item) {
    await tx.orderItem.update({
      where: { id: item.id },
      data: { quantity: chargedMeals },
    });
  }
  return tx.order.update({
    where: { id: bill.id },
    data: { subtotal: total, total },
  });
}

module.exports = {
  fulfilmentNotes,
  createSubscriptionBill,
  adjustBillAfterCancel,
};
