-- Meal plans. Additive only. societyId and Subscription.sellerId are plain columns, not foreign keys.
ALTER TABLE "User" ADD COLUMN "planPayTiming" TEXT NOT NULL DEFAULT 'ADVANCE_ONLY';

CREATE TABLE "MealPlan" (
    "id" TEXT NOT NULL,
    "listingId" TEXT NOT NULL,
    "sellerId" TEXT NOT NULL,
    "societyId" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'draft',
    "pricePerMeal" DOUBLE PRECISION NOT NULL,
    "cookDays" INTEGER[] NOT NULL,
    "deliveryMinute" INTEGER NOT NULL,
    "noticeHours" INTEGER NOT NULL,
    "durationsDays" INTEGER[] NOT NULL,
    "cadences" TEXT[] NOT NULL,
    "fulfilmentMethod" TEXT NOT NULL,
    "maxSubscribers" INTEGER,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "MealPlan_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "Subscription" (
    "id" TEXT NOT NULL,
    "planId" TEXT NOT NULL,
    "buyerId" TEXT NOT NULL,
    "sellerId" TEXT NOT NULL,
    "societyId" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "cadence" TEXT NOT NULL,
    "durationDays" INTEGER NOT NULL,
    "startDate" VARCHAR(10) NOT NULL,
    "mealsTotal" INTEGER NOT NULL,
    "pricePerMeal" DOUBLE PRECISION NOT NULL,
    "totalAmount" DOUBLE PRECISION NOT NULL,
    "payTiming" TEXT NOT NULL,
    "cookDays" INTEGER[] NOT NULL,
    "deliveryMinute" INTEGER NOT NULL,
    "noticeHours" INTEGER NOT NULL,
    "fulfilmentMethod" TEXT NOT NULL,
    "billOrderId" TEXT NOT NULL,
    "cancelledBy" TEXT,
    "cancelledAt" TIMESTAMP(3),
    "endedAt" TIMESTAMP(3),
    "reconciledAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Subscription_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "SubscriptionDrop" (
    "id" TEXT NOT NULL,
    "subscriptionId" TEXT NOT NULL,
    "dropDate" VARCHAR(10) NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'scheduled',
    "changedBy" TEXT,
    "replacementForDropId" TEXT,
    "skippedAt" TIMESTAMP(3),
    "deliveredAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "SubscriptionDrop_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "MealPlan_listingId_key" ON "MealPlan"("listingId");
CREATE INDEX "MealPlan_sellerId_status_idx" ON "MealPlan"("sellerId", "status");
CREATE INDEX "MealPlan_societyId_status_idx" ON "MealPlan"("societyId", "status");

CREATE UNIQUE INDEX "Subscription_billOrderId_key" ON "Subscription"("billOrderId");
CREATE INDEX "Subscription_buyerId_status_idx" ON "Subscription"("buyerId", "status");
CREATE INDEX "Subscription_sellerId_status_idx" ON "Subscription"("sellerId", "status");
CREATE INDEX "Subscription_planId_status_idx" ON "Subscription"("planId", "status");
CREATE INDEX "Subscription_status_reconciledAt_idx" ON "Subscription"("status", "reconciledAt");

CREATE UNIQUE INDEX "SubscriptionDrop_subscriptionId_dropDate_key" ON "SubscriptionDrop"("subscriptionId", "dropDate");
CREATE INDEX "SubscriptionDrop_dropDate_status_idx" ON "SubscriptionDrop"("dropDate", "status");

CREATE UNIQUE INDEX "Subscription_one_open_per_buyer_plan"
  ON "Subscription" ("buyerId", "planId")
  WHERE "status" IN ('pending_payment', 'active');

ALTER TABLE "MealPlan" ADD CONSTRAINT "MealPlan_listingId_fkey" FOREIGN KEY ("listingId") REFERENCES "Listing"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "MealPlan" ADD CONSTRAINT "MealPlan_sellerId_fkey" FOREIGN KEY ("sellerId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Subscription" ADD CONSTRAINT "Subscription_planId_fkey" FOREIGN KEY ("planId") REFERENCES "MealPlan"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Subscription" ADD CONSTRAINT "Subscription_buyerId_fkey" FOREIGN KEY ("buyerId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Subscription" ADD CONSTRAINT "Subscription_billOrderId_fkey" FOREIGN KEY ("billOrderId") REFERENCES "Order"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "SubscriptionDrop" ADD CONSTRAINT "SubscriptionDrop_subscriptionId_fkey" FOREIGN KEY ("subscriptionId") REFERENCES "Subscription"("id") ON DELETE CASCADE ON UPDATE CASCADE;
