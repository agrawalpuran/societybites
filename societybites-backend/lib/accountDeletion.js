const prisma = require("./prisma");
const {
  assertNoOpenAsBuyer,
  assertNoOpenAsSeller,
  assertNoUnpaidPackBillsAsBuyer,
} = require("./subscriptions/subscriptionGuards");

const ANONYMIZED_PHONE_PREFIX = "deleted_";

/** Accounts anonymized for privacy; row kept for order/listing FK history. */
function isAnonymizedDeletedUser(user) {
  if (!user) return true;
  return String(user.phone || "").startsWith(ANONYMIZED_PHONE_PREFIX);
}

/** Prisma filter for live people (excludes deleted_ tombstones). */
const liveAccountWhere = {
  NOT: { phone: { startsWith: ANONYMIZED_PHONE_PREFIX } },
};

/**
 * Privacy-preserving account deletion for SocietyBites.
 *
 * The User row is retained (anonymized + suspended) because Order.buyerId,
 * Listing.sellerId, Review.reviewerId, and PreOrderCampaign.sellerId are
 * required FKs without ON DELETE CASCADE. Marketplace history stays intact
 * without exposing personal data.
 */
async function deleteAuthenticatedAccount(userId) {
  if (!userId) {
    const err = new Error("Authenticated user is required");
    err.statusCode = 401;
    throw err;
  }

  return prisma.$transaction(async (tx) => {
    const user = await tx.user.findUnique({ where: { id: userId } });
    if (!user) {
      const err = new Error("User not found");
      err.statusCode = 404;
      throw err;
    }
    if (user.suspended && String(user.phone || "").startsWith("deleted_")) {
      return { alreadyDeleted: true, userId };
    }

    await assertNoOpenAsBuyer(tx, userId, "delete");
    await assertNoOpenAsSeller(tx, userId, "delete");
    await assertNoUnpaidPackBillsAsBuyer(tx, userId);
    await tx.mealPlan.updateMany({
      where: { sellerId: userId, status: { in: ["draft", "open", "paused"] } },
      data: { status: "closed" },
    });

    await tx.refreshToken.deleteMany({ where: { userId } });
    await tx.deviceToken.deleteMany({ where: { userId } });
    await tx.buyerAddress.deleteMany({ where: { userId } });
    await tx.kitchenMove.updateMany({
      where: { userId, status: "PENDING" },
      data: { status: "CANCELLED" },
    });

    await tx.listing.updateMany({
      where: { sellerId: userId, campaignId: null },
      data: { status: "inactive" },
    });

    await tx.preOrderCampaign.updateMany({
      where: {
        sellerId: userId,
        status: { in: ["draft", "open"] },
      },
      data: { status: "cancelled" },
    });

    await tx.review.updateMany({
      where: { reviewerId: userId },
      data: {
        hidden: true,
        comment: null,
        tags: [],
      },
    });

    await tx.user.update({
      where: { id: userId },
      data: {
        phone: `deleted_${userId}`,
        name: null,
        profilePhotoUrl: null,
        upiId: null,
        upiDisplayName: null,
        upiAccountType: "PERSONAL",
        paymentEnabled: false,
        role: "buyer",
        sellingReachLevel: "MY_SOCIETY",
        fulfilmentMode: "BUYER_PICKUP",
        deliveryCharge: 0,
        deliveryChargeInSociety: 0,
        deliveryChargeNearby: 0,
        deliveryChargeExtended: 0,
        kitchenOpensAt: null,
        kitchenClosesAt: null,
        societyId: null,
        flatId: null,
        suspended: true,
        addressProofUrl: null,
        addressProofStatus: null,
        addressProofReviewedAt: null,
        addressProofReviewedBy: null,
      },
    });

    return { alreadyDeleted: false, userId };
  }, { maxWait: 10000, timeout: 20000 });
}

module.exports = {
  ANONYMIZED_PHONE_PREFIX,
  deleteAuthenticatedAccount,
  isAnonymizedDeletedUser,
  liveAccountWhere,
};
