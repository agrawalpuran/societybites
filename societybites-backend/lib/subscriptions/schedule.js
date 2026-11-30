/**
 * Pure pack dates and cutoff classification. No database.
 * Cadence steps count cook days, not calendar days.
 */

const { addDays, isoWeekday, istInstant, isValidYmd } = require("./istTime");

const CADENCE_STEP = {
  EVERY_DAY: 1,
  EVERY_2ND_DAY: 2,
  EVERY_3RD_DAY: 3,
};

function httpError(statusCode, message, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  err.code = code;
  return err;
}

/** Same half-up rounding as `money` in lib/coupons.js. */
function round2(value) {
  return Math.round(Number(value) * 100) / 100;
}

function cadenceStep(cadence) {
  const step = CADENCE_STEP[cadence];
  if (!step) {
    throw httpError(
      400,
      "cadence must be EVERY_DAY, EVERY_2ND_DAY, or EVERY_3RD_DAY",
      "INVALID_CADENCE"
    );
  }
  return step;
}

function cookDaySet(cookDays) {
  return new Set((Array.isArray(cookDays) ? cookDays : []).map(Number));
}

function generateDropDates({ startDate, durationDays, cookDays, cadence }) {
  if (!isValidYmd(startDate)) {
    throw httpError(400, "startDate must be YYYY-MM-DD", "INVALID_START_DATE");
  }
  const step = cadenceStep(cadence);
  const days = Number(durationDays);
  if (!Number.isInteger(days) || days < 1) {
    throw httpError(400, "durationDays must be a positive whole number", "INVALID_DURATION");
  }
  const cook = cookDaySet(cookDays);
  const end = addDays(startDate, days - 1);
  const eligible = [];
  for (let ymd = startDate; ymd <= end; ymd = addDays(ymd, 1)) {
    if (cook.has(isoWeekday(ymd))) eligible.push(ymd);
  }
  const dates = [];
  for (let index = 0; index < eligible.length; index += step) {
    dates.push(eligible[index]);
  }
  if (!dates.length) {
    throw httpError(
      400,
      "No cooking days fall in this pack. Pick another start date.",
      "NO_MEALS_IN_PACK"
    );
  }
  return dates;
}

function nextDropDateAfter({ lastDate, cookDays, cadence }) {
  if (!isValidYmd(lastDate)) {
    throw httpError(400, "lastDate must be YYYY-MM-DD", "INVALID_START_DATE");
  }
  const step = cadenceStep(cadence);
  const cook = cookDaySet(cookDays);
  let found = 0;
  let ymd = lastDate;
  for (let guard = 0; guard < 366; guard += 1) {
    ymd = addDays(ymd, 1);
    if (!cook.has(isoWeekday(ymd))) continue;
    found += 1;
    if (found === step) return ymd;
  }
  throw httpError(
    400,
    "No cooking days fall in this pack. Pick another start date.",
    "NO_MEALS_IN_PACK"
  );
}

function cutoffAt(sub, dropDate) {
  const delivery = istInstant(dropDate, sub.deliveryMinute);
  return new Date(delivery.getTime() - Number(sub.noticeHours) * 3600 * 1000);
}

function classifyChange(sub, drop, now) {
  if (!drop || drop.status !== "scheduled") return "LOCKED";
  const at = now instanceof Date ? now.getTime() : new Date(now).getTime();
  const delivery = istInstant(drop.dropDate, sub.deliveryMinute).getTime();
  if (at >= delivery) return "LOCKED";
  if (at >= cutoffAt(sub, drop.dropDate).getTime()) return "LATE";
  return "FREE";
}

module.exports = {
  CADENCE_STEP,
  round2,
  cadenceStep,
  generateDropDates,
  nextDropDateAfter,
  cutoffAt,
  classifyChange,
};
