const prismaPath = require.resolve("../lib/prisma");
const rows = new Map();
let failReads = false;

require.cache[prismaPath] = {
  id: prismaPath,
  filename: prismaPath,
  loaded: true,
  exports: {
    appSetting: {
      findUnique: async ({ where }) => {
        if (failReads) throw new Error("db down");
        if (!rows.has(where.key)) return null;
        return { key: where.key, value: rows.get(where.key) };
      },
      upsert: async ({ where, update, create }) => {
        const value = update && update.value != null ? update.value : create.value;
        rows.set(where.key, value);
        return { key: where.key, value };
      },
    },
  },
};

const {
  SUBSCRIPTIONS_MODE_KEY,
  SUBSCRIPTIONS_ALLOWLIST_KEY,
  normalizeSubscriptionsMode,
  getSubscriptionsMode,
  getSubscriptionsAllowlist,
  setSubscriptionsMode,
  setSubscriptionsAllowlist,
  sellerMayOfferPlans,
  assertCanCreateSubscriptions,
  assertPlanPayTimingUpdate,
  ADVANCE_ONLY,
  ALLOW_PAY_AFTER,
} = require("../lib/subscriptions/subscriptionSetting");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

async function expectThrow(fn, statusCode, code) {
  try {
    await fn();
  } catch (err) {
    assert(err.statusCode === statusCode, `status ${err.statusCode} ${err.message}`);
    if (code) assert(err.code === code, `code ${err.code}`);
    return;
  }
  throw new Error("expected throw");
}

async function main() {
  assert(normalizeSubscriptionsMode(undefined) === "off", "missing mode is off");
  assert(normalizeSubscriptionsMode(null) === "off", "null mode is off");
  assert(normalizeSubscriptionsMode("") === "off", "blank mode is off");
  assert(normalizeSubscriptionsMode("junk") === "off", "junk mode is off");
  assert(normalizeSubscriptionsMode("MAYBE") === "off", "unknown mode is off");
  assert(normalizeSubscriptionsMode("ON") === "on", "uppercase on");
  assert(normalizeSubscriptionsMode(" Allowlist ") === "allowlist", "uppercase allowlist");
  assert(normalizeSubscriptionsMode("OFF") === "off", "uppercase off");

  rows.clear();
  failReads = false;
  assert((await getSubscriptionsMode()) === "off", "missing row is off");
  assert((await getSubscriptionsAllowlist()).length === 0, "missing allowlist");

  rows.set(SUBSCRIPTIONS_MODE_KEY, "BANANA");
  assert((await getSubscriptionsMode()) === "off", "stored junk is off");
  rows.set(SUBSCRIPTIONS_MODE_KEY, "ON");
  assert((await getSubscriptionsMode()) === "on", "stored uppercase on");

  rows.set(
    SUBSCRIPTIONS_ALLOWLIST_KEY,
    JSON.stringify(["9800000001", "+919800000001", "not-a-phone"])
  );
  const parsed = await getSubscriptionsAllowlist();
  assert(parsed.length === 1 && parsed[0] === "+919800000001", "allowlist parse and dedupe");
  rows.set(SUBSCRIPTIONS_ALLOWLIST_KEY, "not-json");
  assert((await getSubscriptionsAllowlist()).length === 0, "invalid allowlist json");

  failReads = true;
  assert((await getSubscriptionsMode()) === "off", "mode read error is off");
  assert((await getSubscriptionsAllowlist()).length === 0, "allowlist read error is empty");
  failReads = false;

  rows.clear();
  assert((await sellerMayOfferPlans("+919800000001")) === false, "off blocks seller");
  rows.set(SUBSCRIPTIONS_MODE_KEY, "on");
  assert((await sellerMayOfferPlans(null)) === true, "on allows any seller");
  rows.set(SUBSCRIPTIONS_MODE_KEY, "OFF");
  assert((await sellerMayOfferPlans("+919800000001")) === false, "explicit off blocks");
  rows.set(SUBSCRIPTIONS_MODE_KEY, "allowlist");
  rows.set(SUBSCRIPTIONS_ALLOWLIST_KEY, JSON.stringify(["+919800000002"]));
  assert((await sellerMayOfferPlans("9800000002")) === true, "allowlist matches seller");
  assert((await sellerMayOfferPlans("+919800000001")) === false, "allowlist misses seller");
  assert((await sellerMayOfferPlans("")) === false, "allowlist needs a seller phone");
  rows.set(SUBSCRIPTIONS_MODE_KEY, "nope");
  assert((await sellerMayOfferPlans("+919800000002")) === false, "junk mode blocks");

  rows.set(SUBSCRIPTIONS_MODE_KEY, "off");
  await expectThrow(
    () => assertCanCreateSubscriptions({ phone: "+919800000002" }),
    403,
    "SUBSCRIPTIONS_OFF"
  );
  rows.set(SUBSCRIPTIONS_MODE_KEY, "on");
  await assertCanCreateSubscriptions({ phone: "+919800000002" });

  await expectThrow(
    () => setSubscriptionsMode("sometimes"),
    400
  );
  assert((await setSubscriptionsMode(" ON ")) === "on", "set mode stores lowercase");
  const phones = await setSubscriptionsAllowlist(["9800000003", "+919800000003"]);
  assert(phones.length === 1 && phones[0] === "+919800000003", "set allowlist canonical");
  await expectThrow(() => setSubscriptionsAllowlist("abc"), 400);
  await expectThrow(() => setSubscriptionsAllowlist({ phone: "9800000001" }), 400);

  assert(
    assertPlanPayTimingUpdate({ requested: ADVANCE_ONLY, role: "seller" }) === ADVANCE_ONLY,
    "seller advance"
  );
  assert(
    assertPlanPayTimingUpdate({
      requested: ALLOW_PAY_AFTER,
      role: "super_admin",
    }) === ALLOW_PAY_AFTER,
    "super admin pay after"
  );
  await expectThrow(
    () => assertPlanPayTimingUpdate({ requested: ADVANCE_ONLY, role: "buyer" }),
    400
  );
  await expectThrow(
    () => assertPlanPayTimingUpdate({ requested: "advance_only", role: "seller" }),
    400
  );

  console.log("subscription-setting tests passed");
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
