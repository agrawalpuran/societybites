-- Week menu. Additive. Do not edit 20261127120000_meal_plans.
ALTER TABLE "MealPlan" ADD COLUMN "dayMenu" JSONB NOT NULL DEFAULT '{}';
ALTER TABLE "SubscriptionDrop" ADD COLUMN "menuLabel" TEXT;
