const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser } = require("../middleware/requireUser");
const {
  serializeOrder,
  serializeOrderStatusPatch,
} = require("../utils/listingSerializer");
const {
  notifyBuyerMarkedPaid,
  notifyPaymentConfirmed,
  notifyReadyBy,
  notifyStatusChange,
  flushNotification,
} = require("../utils/notifications");
const { sendWhatsAppCompletedNotification } = require("../lib/whatsappCloud");
const { parseOptionalReadyAt } = require("../lib/orderReadyTime");
const {
  isUpiFoodCashDeliverySplit,
  upiPayableAmountForOrder,
  assertCanCompleteOrder,
} = require("../lib/delayedDeliveryCharge");
const { CASHFREE } = require("../lib/payments/providers");
const logger = require("../lib/logger");
const { onSubscriptionBillPaid } = require("../lib/subscriptions/subscriptionService");
const {
  beginCheckout,
  savePayoutProfile,
  publicPayoutProfile,
} = require("../lib/payments/paymentService");

const router = express.Router();

function rejectGatewayManualConfirm(order, res) {
  if (order.paymentProvider === CASHFREE) {
    res.status(400).json({
      error: "This order is paid through Cashfree. Wait for confirmation.",
    });
    return true;
  }
  return false;
}

router.get(
  "/payout-profile",
  requireUser,
  asyncHandler(async (req, res) => {
    const profile = await prisma.sellerPayoutProfile.findUnique({
      where: { userId: req.user.id },
    });
    res.json(publicPayoutProfile(profile, req.user));
  })
);

router.put(
  "/payout-profile",
  requireUser,
  asyncHandler(async (req, res) => {
    const profile = await savePayoutProfile({ user: req.user, body: req.body || {} });
    res.json(publicPayoutProfile(profile, req.user));
  })
);

router.post(
  "/:orderId/checkout",
  requireUser,
  asyncHandler(async (req, res) => {
    const session = await beginCheckout({
      orderId: req.params.orderId,
      userId: req.user.id,
      returnOrigin: req.body && req.body.returnOrigin,
    });
    res.json(session);
  })
);

const orderInclude = {
  items: {
    include: {
      listing: {
        include: {
          seller: { include: { flat: true } },
          reviews: { select: { rating: true } },
        },
      },
    },
  },
};

function isOrderSeller(order, userId) {
  return order.items.some((item) => item.listing.sellerId === userId);
}

router.post(
  "/:orderId/mark-paid",
  requireUser,
  asyncHandler(async (req, res) => {
    const { upiTransactionRef } = req.body || {};

    const order = await prisma.order.findUnique({
      where: { id: req.params.orderId },
      include: orderInclude,
    });

    if (!order) {
      return res.status(404).json({ error: "Order not found" });
    }

    if (order.buyerId !== req.user.id) {
      return res.status(403).json({ error: "Only the buyer can mark payment" });
    }

    if (order.paymentMethod !== "upi") {
      return res.status(400).json({
        error:
          "Mark paid is only for UPI orders. Cash is confirmed by the seller at handover.",
      });
    }

    if (rejectGatewayManualConfirm(order, res)) return;

    if (!["accepted", "preparing", "ready"].includes(order.status)) {
      return res.status(400).json({
        error: "Order must be accepted or ready to mark payment",
      });
    }

    if (order.paymentStatus !== "pending") {
      return res.status(400).json({ error: "Payment has already been marked" });
    }

    const updated = await prisma.order.update({
      where: { id: order.id },
      data: {
        paymentStatus: "buyer_marked_paid",
        buyerMarkedPaidAt: new Date(),
        ...(upiTransactionRef && { upiTransactionRef }),
      },
      include: orderInclude,
    });

    res.json(serializeOrder(updated, { viewerUserId: req.user.id }));

    void flushNotification(notifyBuyerMarkedPaid(updated));
  })
);

router.post(
  "/:orderId/confirm",
  requireUser,
  asyncHandler(async (req, res) => {
    const order = await prisma.order.findUnique({
      where: { id: req.params.orderId },
      include: orderInclude,
    });

    if (!order) {
      return res.status(404).json({ error: "Order not found" });
    }

    if (!isOrderSeller(order, req.user.id)) {
      return res.status(403).json({ error: "Only the seller can confirm payment" });
    }

    if (order.paymentMethod !== "upi") {
      return res.status(400).json({
        error: "Use confirm-cash for cash on delivery orders",
      });
    }

    if (rejectGatewayManualConfirm(order, res)) return;

    if (order.paymentStatus !== "buyer_marked_paid") {
      return res.status(400).json({ error: "Payment has not been marked by buyer" });
    }

    let readyPatch = {};
    try {
      const parsed = parseOptionalReadyAt(req.body || {});
      if (!parsed.omit) {
        readyPatch = { expectedReadyAt: parsed.readyAt };
      }
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const updated = await prisma.order.update({
      where: { id: order.id },
      data: {
        paymentStatus: "seller_confirmed",
        sellerConfirmedPaidAt: new Date(),
        ...readyPatch,
        ...(order.type === "subscription_pack" && order.status === "accepted"
          ? { status: "completed", completedAt: new Date() }
          : {}),
      },
      include: orderInclude,
    });

    if (updated.type === "subscription_pack") {
      try {
        await onSubscriptionBillPaid(prisma, updated);
      } catch (err) {
        logger.error("subscription", err.message || String(err));
      }
    }

    console.log(`[PAYMENT] Confirmed for ${order.orderNumber} by seller ${req.user.phone}`);

    res.json(serializeOrderStatusPatch(updated, { viewerUserId: req.user.id }));

    void flushNotification(notifyPaymentConfirmed(updated));
    if (Object.prototype.hasOwnProperty.call(readyPatch, "expectedReadyAt")) {
      void flushNotification(
        notifyReadyBy(updated, readyPatch.expectedReadyAt == null)
      );
    }
  })
);

/**
 * POST /payments/:orderId/confirm-cash
 * Seller confirms physical cash received after pickup (COD).
 * Sets paymentStatus=paid; does not auto-complete the order.
 */
router.post(
  "/:orderId/confirm-cash",
  requireUser,
  asyncHandler(async (req, res) => {
    const order = await prisma.order.findUnique({
      where: { id: req.params.orderId },
      include: orderInclude,
    });

    if (!order) {
      return res.status(404).json({ error: "Order not found" });
    }

    if (!isOrderSeller(order, req.user.id)) {
      return res.status(403).json({
        error: "Only the seller can confirm cash payment for this order",
      });
    }

    if (order.paymentMethod !== "cash") {
      return res.status(400).json({
        error: "This endpoint is only for cash on delivery orders",
      });
    }

    if (["cancelled", "rejected"].includes(order.status)) {
      return res.status(400).json({
        error: `Cannot confirm payment for a ${order.status} order`,
      });
    }

    // Idempotent: already paid → return current order, keep original timestamp.
    if (order.paymentStatus === "paid") {
      return res.json(serializeOrderStatusPatch(order, { viewerUserId: req.user.id }));
    }

    if (!["ready", "picked_up"].includes(order.status)) {
      return res.status(400).json({
        error: "Cash payment can only be confirmed when the order is ready for handover",
      });
    }

    if (
      order.paymentStatus !== "pending" &&
      order.paymentStatus !== "buyer_marked_paid"
    ) {
      return res.status(400).json({
        error: `Cannot confirm cash payment while payment status is "${order.paymentStatus}"`,
      });
    }

    const updated = await prisma.order.update({
      where: { id: order.id },
      data: {
        paymentStatus: "paid",
        sellerConfirmedPaidAt: new Date(),
      },
      include: orderInclude,
    });

    console.log(
      `[PAYMENT] Cash confirmed for ${order.orderNumber} by seller ${req.user.phone}`
    );

    res.json(serializeOrderStatusPatch(updated, { viewerUserId: req.user.id }));

    void flushNotification(notifyPaymentConfirmed(updated));
  })
);

/**
 * POST /payments/:orderId/confirm-delivery-cash
 * Seller confirms delivery fee cash received (UPI food + cash delivery outside society).
 */
router.post(
  "/:orderId/confirm-delivery-cash",
  requireUser,
  asyncHandler(async (req, res) => {
    const order = await prisma.order.findUnique({
      where: { id: req.params.orderId },
      include: orderInclude,
    });

    if (!order) {
      return res.status(404).json({ error: "Order not found" });
    }

    if (!isOrderSeller(order, req.user.id)) {
      return res.status(403).json({
        error: "Only the seller can confirm delivery cash for this order",
      });
    }

    if (!isUpiFoodCashDeliverySplit(order)) {
      return res.status(400).json({
        error: "This endpoint is only for outside-society UPI orders with cash delivery",
      });
    }

    if (["cancelled", "rejected"].includes(order.status)) {
      return res.status(400).json({
        error: `Cannot confirm delivery cash for a ${order.status} order`,
      });
    }

    if (order.deliveryCashConfirmedAt) {
      return res.json(serializeOrderStatusPatch(order, { viewerUserId: req.user.id }));
    }

    const charge = Number(order.deliveryCharge || 0);
    if (charge <= 0) {
      return res.status(400).json({
        error: "No delivery fee to confirm for this order",
      });
    }

    if (!["ready", "picked_up"].includes(order.status)) {
      return res.status(400).json({
        error: "Delivery cash can only be confirmed when the order is ready for handover",
      });
    }

    const now = new Date();
    const data = { deliveryCashConfirmedAt: now };
    const candidate = { ...order, deliveryCashConfirmedAt: now };
    try {
      assertCanCompleteOrder(candidate);
      data.status = "completed";
      data.completedAt = now;
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const updated = await prisma.order.update({
      where: { id: order.id },
      data,
      include: orderInclude,
    });

    console.log(
      `[PAYMENT] Delivery cash confirmed for ${order.orderNumber} by seller ${req.user.phone}`
    );

    res.json(serializeOrderStatusPatch(updated, { viewerUserId: req.user.id }));

    if (updated.status === "completed") {
      void flushNotification(notifyStatusChange(updated, "completed"));
      void sendWhatsAppCompletedNotification(updated);
    }
  })
);

router.get(
  "/:orderId",
  requireUser,
  asyncHandler(async (req, res) => {
    const order = await prisma.order.findUnique({
      where: { id: req.params.orderId },
      include: orderInclude,
    });

    if (!order) {
      return res.status(404).json({ error: "Order not found" });
    }

    const isBuyer = order.buyerId === req.user.id;
    const isSeller = isOrderSeller(order, req.user.id);

    if (!isBuyer && !isSeller) {
      return res.status(403).json({ error: "Not allowed to view payment info" });
    }

    const seller = order.items[0]?.listing?.seller;

    res.json({
      paymentStatus: order.paymentStatus || "pending",
      paymentMethod: order.paymentMethod,
      paymentProvider: order.paymentProvider || "direct_upi",
      splitStatus: order.splitStatus || null,
      gatewayUpiLink: order.gatewayUpiLink || null,
      gatewayQrPayload: order.gatewayQrPayload || null,
      total: order.total,
      upiPayableAmount: upiPayableAmountForOrder(order),
      buyerMarkedPaidAt: order.buyerMarkedPaidAt || null,
      sellerConfirmedPaidAt: order.sellerConfirmedPaidAt || null,
      upiTransactionRef: order.upiTransactionRef || null,
      sellerUpiId: seller?.upiId || null,
      sellerUpiDisplayName: seller?.upiDisplayName || null,
      sellerUpiAccountType: seller?.upiAccountType || "PERSONAL",
    });
  })
);

module.exports = router;
