const { catalogListWhere, isRegularMarketplaceListing } = require("../lib/listingCatalog");
const {
  assertNextPlanStatus,
  menuForDates,
  parseMealPlanCreate,
  parseMealPlanPatch,
} = require("../lib/subscriptions/mealPlanInput");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

function expectThrow(fn, messagePart) {
  try {
    fn();
  } catch (err) {
    assert(err.statusCode === 400, `status ${err.statusCode}: ${err.message}`);
    if (messagePart) {
      assert(String(err.message).includes(messagePart), err.message);
    }
    return;
  }
  throw new Error("expected throw");
}

function validBody(overrides) {
  return {
    name: "Lunch thali",
    description: "Rice, dal, one sabzi, two rotis",
    foodType: "VEG",
    pricePerMeal: 100,
    cookDays: [1, 2, 3, 4, 5, 6],
    deliveryMinute: 780,
    noticeHours: 24,
    durationsDays: [10, 7],
    cadences: ["EVERY_2ND_DAY", "EVERY_DAY"],
    fulfilmentMethod: "pickup",
    maxSubscribers: 20,
    publish: true,
    dayMenu: {
      1: " Rajma ",
      2: "Khichdi",
      3: "Chole",
      4: "Dal",
      5: "Paneer",
      6: "Mix veg",
      7: "Poha",
    },
    ...overrides,
  };
}

function main() {
  const created = parseMealPlanCreate(validBody({ pricePerMeal: 10.126 }));
  assert(created.listing.catalogType === "PLAN", "carrier catalog");
  assert(created.listing.status === "inactive", "carrier stays inactive");
  assert(created.listing.price === 10.13, "price rounds to 2 decimals");
  assert(created.plan.pricePerMeal === 10.13, "plan price matches");
  assert(created.plan.status === "open", "publish opens the plan");
  assert(created.plan.dayMenu["1"] === "Rajma", "dish names are trimmed");
  assert(created.plan.dayMenu["7"] === undefined, "a dish outside the cook days is dropped");
  assert(created.plan.durationsDays.join() === "7,10", "durations stay in pack order");
  assert(
    created.plan.cadences.join() === "EVERY_DAY,EVERY_2ND_DAY",
    "cadences stay in fixed order"
  );
  assert(created.listing.quantity === 1, "carrier quantity");
  assert(created.listing.sellerId === undefined, "seller comes from the JWT later");

  const draft = parseMealPlanCreate(validBody({ publish: false, maxSubscribers: null }));
  assert(draft.plan.status === "draft", "missing publish stays draft");
  assert(draft.plan.maxSubscribers === null, "null cap");
  const unnamed = parseMealPlanCreate(validBody({ publish: false, dayMenu: undefined }));
  assert(Object.keys(unnamed.plan.dayMenu).length === 0, "a draft may omit dish names");
  expectThrow(() => parseMealPlanCreate(validBody({ dayMenu: undefined })), "Name every cook day");
  expectThrow(() => parseMealPlanCreate(validBody({ dayMenu: { 1: "A" } })), "2 to 40");

  const menu = menuForDates(["2026-12-09", "2026-12-10", "2026-12-14"], {
    1: "Rajma",
    3: "Chole",
    4: "Dal",
  });
  assert(menu[0].weekday === 3 && menu[0].label === "Chole", "Wednesday keeps Wednesday's dish");
  assert(menu[1].date === "2026-12-10" && menu[1].label === "Dal", "the next date is Thursday");
  assert(menu[2].weekday === 1 && menu[2].label === "Rajma", "the next Monday repeats Monday's dish");

  expectThrow(() => parseMealPlanCreate(validBody({ name: "A" })), "2 to 80");
  expectThrow(() => parseMealPlanCreate(validBody({ pricePerMeal: 0 })), "greater than 0");
  expectThrow(() => parseMealPlanCreate(validBody({ pricePerMeal: 5000.01 })), "5000");
  expectThrow(() => parseMealPlanCreate(validBody({ cookDays: [1, 1] })), "unique");
  expectThrow(() => parseMealPlanCreate(validBody({ cookDays: [] })), "cook day");
  expectThrow(() => parseMealPlanCreate(validBody({ deliveryMinute: 7 })), "5 minutes");
  expectThrow(() => parseMealPlanCreate(validBody({ noticeHours: 5 })), "48");
  expectThrow(() => parseMealPlanCreate(validBody({ durationsDays: [14] })), "10");
  expectThrow(() => parseMealPlanCreate(validBody({ cadences: ["WEEKLY"] })), "Cadence");
  expectThrow(() => parseMealPlanCreate(validBody({ fulfilmentMethod: "partner" })), "pickup");
  expectThrow(() => parseMealPlanCreate(validBody({ maxSubscribers: 0 })), "1 to 500");
  expectThrow(() => parseMealPlanCreate(validBody({ maxSubscribers: 501 })), "1 to 500");
  expectThrow(() => parseMealPlanCreate(validBody({ foodType: "EGG" })), "VEG");

  const patch = parseMealPlanPatch({ name: "Dinner thali", pricePerMeal: 80, status: "closed" });
  assert(patch.listing.name === "Dinner thali", "edit name");
  assert(patch.listing.price === 80, "edit keeps carrier price in sync");
  assert(patch.plan.pricePerMeal === 80, "edit price");
  assert(patch.plan.status === undefined, "edit does not change status");
  assert(patch.changed === true, "edit has changes");
  assert(parseMealPlanPatch({ publish: true }).changed === false, "publish is not an edit");

  assert(assertNextPlanStatus("draft", "open") === "open", "draft can open");
  assert(assertNextPlanStatus("open", "paused") === "paused", "open can pause");
  assert(assertNextPlanStatus("paused", "open") === "open", "paused can resume");
  assert(assertNextPlanStatus("open", "draft") === "draft", "open can return to draft");
  assert(assertNextPlanStatus("open", "open") === "open", "same status is a no-op");
  expectThrow(() => assertNextPlanStatus("draft", "paused"), "not allowed");
  expectThrow(() => assertNextPlanStatus("closed", "open"), "cannot be reopened");
  expectThrow(() => assertNextPlanStatus("open", "live"), "status must be");

  const ownerAll = catalogListWhere({
    catalogType: "all",
    sellerId: "seller-1",
    userId: "seller-1",
  });
  assert(ownerAll.campaignId === null, "owner catalog keeps campaign filter");
  assert(ownerAll.catalogType.in.join() === "REGULAR,PREORDER", "owner all hides PLAN");

  const buyerAll = catalogListWhere({
    catalogType: "ALL",
    sellerId: "seller-1",
    userId: "buyer-1",
  });
  assert(buyerAll.catalogType === "REGULAR", "non-owner all stays regular");

  expectThrow(
    () => catalogListWhere({ catalogType: "PLAN", sellerId: "seller-1", userId: "seller-1" }),
    "REGULAR, PREORDER, or all"
  );

  assert(
    isRegularMarketplaceListing({ catalogType: "REGULAR", campaignId: null }) === true,
    "regular listing"
  );
  assert(
    isRegularMarketplaceListing({ campaignId: null }) === true,
    "missing catalog type stays regular"
  );
  assert(
    isRegularMarketplaceListing({ catalogType: "PLAN", campaignId: null }) === false,
    "plan carrier is not a marketplace listing"
  );
  assert(
    isRegularMarketplaceListing({ catalogType: "PREORDER", campaignId: null }) === false,
    "preorder stays excluded"
  );
  assert(
    isRegularMarketplaceListing({ catalogType: "REGULAR", campaignId: "campaign-1" }) === false,
    "campaign copy stays excluded"
  );

  console.log("subscription meal plan input tests passed");
}

main();
