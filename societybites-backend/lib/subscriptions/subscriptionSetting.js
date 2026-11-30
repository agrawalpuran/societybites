function db() {
  return require("../prisma");
}

const { parseAllowlist, normalizeAllowlistPhone } = require("../delivery/deliverySetting");

const SUBSCRIPTIONS_MODE_KEY = "subscriptions_mode";
const SUBSCRIPTIONS_ALLOWLIST_KEY = "subscriptions_allowlist";

const OFF = "off";
const ALLOWLIST = "allowlist";
const ON = "on";

const ADVANCE_ONLY = "ADVANCE_ONLY";
const ALLOW_PAY_AFTER = "ALLOW_PAY_AFTER";

function httpError(statusCode, message, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  if (code) err.code = code;
  return err;
}

function normalizeSubscriptionsMode(value) {
  const normalized = String(value == null ? "" : value)
    .trim()
    .toLowerCase();
  if (normalized === ON || normalized === ALLOWLIST || normalized === OFF) {
    return normalized;
  }
  return OFF;
}

function normalizePlanPayTiming(value) {
  return value === ALLOW_PAY_AFTER ? ALLOW_PAY_AFTER : ADVANCE_ONLY;
}

function assertPlanPayTimingUpdate({ requested, role }) {
  if (role !== "seller" && role !== "super_admin") {
    throw httpError(400, "Only sellers can change plan pay timing");
  }
  if (requested !== ADVANCE_ONLY && requested !== ALLOW_PAY_AFTER) {
    throw httpError(
      400,
      "planPayTiming must be ADVANCE_ONLY or ALLOW_PAY_AFTER"
    );
  }
  return requested;
}

async function getSubscriptionsMode() {
  try {
    const row = await db().appSetting.findUnique({
      where: { key: SUBSCRIPTIONS_MODE_KEY },
    });
    if (!row) return OFF;
    return normalizeSubscriptionsMode(row.value);
  } catch (_err) {
    return OFF;
  }
}

async function getSubscriptionsAllowlist() {
  try {
    const row = await db().appSetting.findUnique({
      where: { key: SUBSCRIPTIONS_ALLOWLIST_KEY },
    });
    if (!row) return [];
    return parseAllowlist(row.value);
  } catch (_err) {
    return [];
  }
}

async function setSubscriptionsMode(value) {
  const normalized = String(value == null ? "" : value)
    .trim()
    .toLowerCase();
  if (normalized !== OFF && normalized !== ALLOWLIST && normalized !== ON) {
    throw httpError(400, "subscriptionsMode must be off, allowlist, or on");
  }
  await db().appSetting.upsert({
    where: { key: SUBSCRIPTIONS_MODE_KEY },
    update: { value: normalized },
    create: { key: SUBSCRIPTIONS_MODE_KEY, value: normalized },
  });
  return normalized;
}

async function setSubscriptionsAllowlist(value) {
  let tokens = value;
  if (typeof value === "string") {
    tokens = String(value)
      .split(/[\n\r,;]+/)
      .map((item) => item.trim())
      .filter(Boolean);
    try {
      const parsed = JSON.parse(String(value).trim());
      if (Array.isArray(parsed)) tokens = parsed;
    } catch (_err) {
      // keep newline/comma tokens
    }
  }
  if (!Array.isArray(tokens)) {
    throw httpError(400, "subscriptionsAllowlist must be a list of phones");
  }
  const invalid = [];
  for (const item of tokens) {
    const text = String(item == null ? "" : item).trim();
    if (!text) continue;
    if (!normalizeAllowlistPhone(text)) invalid.push(text);
  }
  if (invalid.length) {
    throw httpError(
      400,
      "subscriptionsAllowlist entries must be 10-digit numbers"
    );
  }
  const phones = parseAllowlist(tokens);
  const stored = JSON.stringify(phones);
  await db().appSetting.upsert({
    where: { key: SUBSCRIPTIONS_ALLOWLIST_KEY },
    update: { value: stored },
    create: { key: SUBSCRIPTIONS_ALLOWLIST_KEY, value: stored },
  });
  return phones;
}

async function getSubscriptionsAdminPayload() {
  const [subscriptionsMode, subscriptionsAllowlist] = await Promise.all([
    getSubscriptionsMode(),
    getSubscriptionsAllowlist(),
  ]);
  return {
    subscriptionsMode,
    subscriptionsAllowlist,
    subscriptionsAllowlistCount: subscriptionsAllowlist.length,
  };
}

async function sellerMayOfferPlans(sellerPhone) {
  const mode = await getSubscriptionsMode();
  if (mode === ON) return true;
  if (mode !== ALLOWLIST) return false;
  const phone = normalizeAllowlistPhone(sellerPhone);
  if (!phone) return false;
  const allowlist = await getSubscriptionsAllowlist();
  return allowlist.includes(phone);
}

async function assertCanCreateSubscriptions(seller) {
  const allowed = await sellerMayOfferPlans(seller && seller.phone);
  if (!allowed) {
    throw httpError(
      403,
      "Meal plans are turned off for this kitchen",
      "SUBSCRIPTIONS_OFF"
    );
  }
}

module.exports = {
  SUBSCRIPTIONS_MODE_KEY,
  SUBSCRIPTIONS_ALLOWLIST_KEY,
  OFF,
  ALLOWLIST,
  ON,
  ADVANCE_ONLY,
  ALLOW_PAY_AFTER,
  normalizeSubscriptionsMode,
  normalizePlanPayTiming,
  assertPlanPayTimingUpdate,
  getSubscriptionsMode,
  getSubscriptionsAllowlist,
  setSubscriptionsMode,
  setSubscriptionsAllowlist,
  getSubscriptionsAdminPayload,
  sellerMayOfferPlans,
  assertCanCreateSubscriptions,
};
