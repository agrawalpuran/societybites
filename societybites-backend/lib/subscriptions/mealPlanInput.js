const { parseFoodType } = require("../../utils/foodType");
const { isoWeekday } = require("./istTime");
const { round2 } = require("./schedule");

const CADENCES = ["EVERY_DAY", "EVERY_2ND_DAY", "EVERY_3RD_DAY"];
const DURATIONS = [3, 7, 10];
const NOTICE_HOURS = [6, 12, 24, 48];
const FULFILMENT_METHODS = ["pickup", "seller_delivery"];
const PLAN_STATUSES = ["draft", "open", "paused", "closed"];

const STATUS_TRANSITIONS = {
  draft: ["open", "closed"],
  open: ["paused", "closed", "draft"],
  paused: ["open", "closed", "draft"],
  closed: [],
};

function httpError(statusCode, message, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  if (code) err.code = code;
  return err;
}

function asObject(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    throw httpError(400, "Request body must be an object");
  }
  return body;
}

function hasOwn(body, key) {
  return Object.prototype.hasOwnProperty.call(body, key);
}

function parseName(value) {
  const name = String(value == null ? "" : value).trim();
  if (name.length < 2 || name.length > 80) {
    throw httpError(400, "Name must be 2 to 80 characters");
  }
  return name;
}

function parseDescription(value) {
  if (value == null) return null;
  const text = String(value).trim();
  if (text.length > 500) {
    throw httpError(400, "Description must be 500 characters or less");
  }
  return text || null;
}

function parseImageUrl(value) {
  if (value == null || String(value).trim() === "") return null;
  const url = String(value).trim();
  if (url.length > 2048) {
    throw httpError(400, "Image address is too long");
  }
  return url;
}

function parsePickup(value) {
  const text = String(value == null ? "" : value).trim();
  return text || "My Home (Verified)";
}

function parsePrice(value) {
  const price = round2(value);
  if (!Number.isFinite(price) || price <= 0 || price > 5000) {
    throw httpError(400, "Price per meal must be greater than 0 and at most 5000");
  }
  return price;
}

function parseUniqueSubset(value, allowed, invalidMessage) {
  if (!Array.isArray(value) || value.length === 0) {
    throw httpError(400, invalidMessage);
  }
  const seen = new Set();
  const picked = [];
  for (const item of value) {
    if (!allowed.includes(item) || seen.has(item)) {
      throw httpError(400, invalidMessage);
    }
    seen.add(item);
    picked.push(item);
  }
  return allowed.filter((item) => seen.has(item));
}

function parseCookDays(value) {
  if (!Array.isArray(value) || value.length === 0) {
    throw httpError(400, "Choose at least one cook day");
  }
  const seen = new Set();
  const days = [];
  for (const item of value) {
    const day = Number(item);
    if (!Number.isInteger(day) || day < 1 || day > 7 || seen.has(day)) {
      throw httpError(400, "Cook days must be unique weekdays from 1 to 7");
    }
    seen.add(day);
    days.push(day);
  }
  days.sort((a, b) => a - b);
  return days;
}

function parseDeliveryMinute(value) {
  const minute = Number(value);
  if (!Number.isInteger(minute) || minute < 0 || minute > 1439 || minute % 5 !== 0) {
    throw httpError(400, "Delivery time must be a multiple of 5 minutes");
  }
  return minute;
}

function parseNoticeHours(value) {
  const hours = Number(value);
  if (!NOTICE_HOURS.includes(hours)) {
    throw httpError(400, "Notice period must be 6, 12, 24, or 48 hours");
  }
  return hours;
}

function parseDurations(value) {
  if (!Array.isArray(value)) {
    throw httpError(400, "Pack length must be 3, 7, or 10 days");
  }
  const numbers = value.map((item) => Number(item));
  return parseUniqueSubset(
    numbers,
    DURATIONS,
    "Pack length must be 3, 7, or 10 days"
  );
}

function parseCadences(value) {
  return parseUniqueSubset(
    value,
    CADENCES,
    "Cadence must be every day, every 2nd day, or every 3rd day"
  );
}

function parseFulfilment(value) {
  const method = String(value == null ? "" : value).trim();
  if (!FULFILMENT_METHODS.includes(method)) {
    throw httpError(400, "Fulfilment must be pickup or seller delivery");
  }
  return method;
}

function parseMaxSubscribers(value) {
  if (value == null || value === "") return null;
  const cap = Number(value);
  if (!Number.isInteger(cap) || cap < 1 || cap > 500) {
    throw httpError(400, "Subscriber cap must be a whole number from 1 to 500");
  }
  return cap;
}

function parseDayMenu(value, cookDays) {
  if (value == null) return {};
  if (typeof value !== "object" || Array.isArray(value)) {
    throw httpError(400, "Day menu must list a dish for each cook day");
  }
  const allowed = new Set((cookDays || []).map((day) => String(day)));
  const menu = {};
  for (const [key, raw] of Object.entries(value)) {
    if (!allowed.has(String(key))) continue;
    const label = String(raw == null ? "" : raw).trim();
    if (label.length < 2 || label.length > 40) {
      throw httpError(400, "Each dish name must be 2 to 40 characters");
    }
    menu[String(key)] = label;
  }
  return menu;
}

function assertMenuComplete(cookDays, dayMenu) {
  const menu = dayMenu && typeof dayMenu === "object" ? dayMenu : {};
  const missing = (cookDays || []).some((day) => {
    const label = menu[String(day)];
    return typeof label !== "string" || label.trim().length < 2;
  });
  if (missing) {
    throw httpError(400, "Name every cook day before publishing this meal plan");
  }
}

function menuLabelForDate(dayMenu, dropDate) {
  const menu = dayMenu && typeof dayMenu === "object" ? dayMenu : {};
  const label = menu[String(isoWeekday(dropDate))];
  return typeof label === "string" && label.trim() ? label.trim() : null;
}

function menuForDates(dropDates, dayMenu) {
  return (dropDates || []).map((date) => ({
    date,
    weekday: isoWeekday(date),
    label: menuLabelForDate(dayMenu, date),
  }));
}

function parseMealPlanCreate(body) {
  const source = asObject(body);
  const pricePerMeal = parsePrice(source.pricePerMeal);
  const cookDays = parseCookDays(source.cookDays);
  const dayMenu = parseDayMenu(source.dayMenu, cookDays);
  const status = source.publish === true ? "open" : "draft";
  if (status === "open") assertMenuComplete(cookDays, dayMenu);
  return {
    listing: {
      name: parseName(source.name),
      description: parseDescription(source.description),
      imageUrl: parseImageUrl(source.imageUrl),
      foodType: parseFoodType(source.foodType, { required: true }),
      pickupLocation: parsePickup(source.pickupLocation),
      price: pricePerMeal,
      quantity: 1,
      availabilityMode: "READY_NOW",
      categories: [],
      tags: [],
      displayOrder: null,
      catalogType: "PLAN",
      status: "inactive",
    },
    plan: {
      pricePerMeal,
      cookDays,
      dayMenu,
      deliveryMinute: parseDeliveryMinute(source.deliveryMinute),
      noticeHours: parseNoticeHours(source.noticeHours),
      durationsDays: parseDurations(source.durationsDays),
      cadences: parseCadences(source.cadences),
      fulfilmentMethod: parseFulfilment(source.fulfilmentMethod),
      maxSubscribers: parseMaxSubscribers(source.maxSubscribers),
      status,
    },
  };
}

function parseMealPlanPatch(body) {
  const source = asObject(body);
  const listing = {};
  const plan = {};

  if (hasOwn(source, "name")) listing.name = parseName(source.name);
  if (hasOwn(source, "description")) {
    listing.description = parseDescription(source.description);
  }
  if (hasOwn(source, "imageUrl")) listing.imageUrl = parseImageUrl(source.imageUrl);
  if (hasOwn(source, "foodType")) {
    listing.foodType = parseFoodType(source.foodType, { required: true });
  }
  if (hasOwn(source, "pickupLocation")) {
    listing.pickupLocation = parsePickup(source.pickupLocation);
  }
  if (hasOwn(source, "pricePerMeal")) {
    const pricePerMeal = parsePrice(source.pricePerMeal);
    listing.price = pricePerMeal;
    plan.pricePerMeal = pricePerMeal;
  }
  if (hasOwn(source, "cookDays")) plan.cookDays = parseCookDays(source.cookDays);
  if (hasOwn(source, "dayMenu")) {
    plan.dayMenu = parseDayMenu(source.dayMenu, plan.cookDays || [1, 2, 3, 4, 5, 6, 7]);
  }
  if (hasOwn(source, "deliveryMinute")) {
    plan.deliveryMinute = parseDeliveryMinute(source.deliveryMinute);
  }
  if (hasOwn(source, "noticeHours")) plan.noticeHours = parseNoticeHours(source.noticeHours);
  if (hasOwn(source, "durationsDays")) {
    plan.durationsDays = parseDurations(source.durationsDays);
  }
  if (hasOwn(source, "cadences")) plan.cadences = parseCadences(source.cadences);
  if (hasOwn(source, "fulfilmentMethod")) {
    plan.fulfilmentMethod = parseFulfilment(source.fulfilmentMethod);
  }
  if (hasOwn(source, "maxSubscribers")) {
    plan.maxSubscribers = parseMaxSubscribers(source.maxSubscribers);
  }

  return {
    listing,
    plan,
    changed: Object.keys(listing).length + Object.keys(plan).length > 0,
  };
}

function assertNextPlanStatus(current, next) {
  const status = String(next == null ? "" : next).trim();
  if (!PLAN_STATUSES.includes(status)) {
    throw httpError(400, "status must be draft, open, paused, or closed");
  }
  if (current === status) return status;
  if (current === "closed") {
    throw httpError(400, "A closed meal plan cannot be reopened");
  }
  const allowed = STATUS_TRANSITIONS[current] || [];
  if (!allowed.includes(status)) {
    throw httpError(400, "That status change is not allowed");
  }
  return status;
}

module.exports = {
  CADENCES,
  DURATIONS,
  NOTICE_HOURS,
  PLAN_STATUSES,
  parseMealPlanCreate,
  parseMealPlanPatch,
  assertNextPlanStatus,
  parseDayMenu,
  assertMenuComplete,
  menuLabelForDate,
  menuForDates,
};
