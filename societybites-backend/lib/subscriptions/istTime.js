/**
 * IST calendar helpers for meal plans. Asia/Kolkata is UTC+05:30 and has no DST.
 * Arithmetic uses Date.UTC so the host timezone cannot shift a calendar day.
 */

const IST_OFFSET_MS = 330 * 60 * 1000;
const YMD = /^\d{4}-\d{2}-\d{2}$/;

function pad2(value) {
  return String(value).padStart(2, "0");
}

function ymdFromUtcDate(date) {
  return `${date.getUTCFullYear()}-${pad2(date.getUTCMonth() + 1)}-${pad2(date.getUTCDate())}`;
}

function ymdFromDate(date) {
  const instant = date instanceof Date ? date : new Date(date);
  return ymdFromUtcDate(new Date(instant.getTime() + IST_OFFSET_MS));
}

function todayYmd(now) {
  return ymdFromDate(now instanceof Date ? now : new Date(now));
}

function parts(ymd) {
  const [year, month, day] = ymd.split("-").map(Number);
  return { year, month, day };
}

function addDays(ymd, n) {
  const { year, month, day } = parts(ymd);
  return ymdFromUtcDate(new Date(Date.UTC(year, month - 1, day + n)));
}

function isoWeekday(ymd) {
  const { year, month, day } = parts(ymd);
  const sunday = new Date(Date.UTC(year, month - 1, day)).getUTCDay();
  return sunday === 0 ? 7 : sunday;
}

function istInstant(ymd, minuteOfDay) {
  const { year, month, day } = parts(ymd);
  return new Date(Date.UTC(year, month - 1, day, 0, minuteOfDay) - IST_OFFSET_MS);
}

function daysBetween(a, b) {
  const left = parts(a);
  const right = parts(b);
  const ms =
    Date.UTC(right.year, right.month - 1, right.day) -
    Date.UTC(left.year, left.month - 1, left.day);
  return Math.round(ms / 86400000);
}

function isValidYmd(str) {
  if (typeof str !== "string" || !YMD.test(str)) return false;
  const { year, month, day } = parts(str);
  const date = new Date(Date.UTC(year, month - 1, day));
  return (
    date.getUTCFullYear() === year &&
    date.getUTCMonth() === month - 1 &&
    date.getUTCDate() === day
  );
}

module.exports = {
  ymdFromDate,
  todayYmd,
  addDays,
  isoWeekday,
  istInstant,
  daysBetween,
  isValidYmd,
};
