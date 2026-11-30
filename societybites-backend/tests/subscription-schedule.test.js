const {
  ymdFromDate,
  todayYmd,
  addDays,
  isoWeekday,
  istInstant,
  daysBetween,
  isValidYmd,
} = require("../lib/subscriptions/istTime");
const {
  generateDropDates,
  nextDropDateAfter,
  cutoffAt,
  classifyChange,
  round2,
} = require("../lib/subscriptions/schedule");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

function assertThrows(fn, code) {
  let caught = null;
  try {
    fn();
  } catch (err) {
    caught = err;
  }
  assert(caught, `expected ${code}`);
  assert(caught.statusCode === 400, `${code} status ${caught.statusCode}`);
  assert(caught.code === code, `${code} got ${caught.code}: ${caught.message}`);
}

const COOK_MON_SAT = [1, 2, 3, 4, 5, 6];

function dates(durationDays, cadence, startDate = "2026-12-07", cookDays = COOK_MON_SAT) {
  return generateDropDates({ startDate, durationDays, cookDays, cadence });
}

function main() {
  assert(addDays("2026-01-31", 1) === "2026-02-01", "month end");
  assert(addDays("2026-12-31", 1) === "2027-01-01", "year end");
  assert(addDays("2028-02-28", 1) === "2028-02-29", "leap day");
  assert(addDays("2028-02-29", 1) === "2028-03-01", "day after leap day");
  assert(addDays("2027-02-28", 1) === "2027-03-01", "non-leap February");
  assert(daysBetween("2026-12-07", "2026-12-20") === 13, "days between");

  const midnight = istInstant("2026-12-07", 0);
  const late = istInstant("2026-12-07", 23 * 60 + 55);
  assert(midnight.toISOString() === "2026-12-06T18:30:00.000Z", "00:00 IST");
  assert(late.toISOString() === "2026-12-07T18:25:00.000Z", "23:55 IST");
  assert(todayYmd(midnight) === "2026-12-07", "today from midnight IST");
  assert(ymdFromDate(new Date("2026-12-06T18:29:59.000Z")) === "2026-12-06", "still previous IST day");
  assert(isoWeekday("2026-12-07") === 1, "2026-12-07 is Monday");
  assert(isoWeekday("2026-12-13") === 7, "2026-12-13 is Sunday");
  assert(isValidYmd("2028-02-29") === true, "leap date valid");
  assert(isValidYmd("2027-02-29") === false, "non-leap 29 Feb invalid");
  assert(isValidYmd("2026-02-31") === false, "31 Feb invalid");
  assert(isValidYmd("2026-2-01") === false, "unpadded invalid");

  const exampleA = dates(14, "EVERY_2ND_DAY");
  assert(
    exampleA.join(",") === "2026-12-07,2026-12-09,2026-12-11,2026-12-14,2026-12-16,2026-12-18",
    `example A ${exampleA.join(",")}`
  );

  const everyDay = dates(14, "EVERY_DAY");
  assert(everyDay.length === 12, `every day 14 got ${everyDay.length}`);
  assert(everyDay[0] === "2026-12-07" && everyDay[11] === "2026-12-19", "every day span");
  assert(!everyDay.includes("2026-12-13") && !everyDay.includes("2026-12-20"), "Sundays excluded");

  const everyThird = dates(14, "EVERY_3RD_DAY");
  assert(
    everyThird.join(",") === "2026-12-07,2026-12-10,2026-12-14,2026-12-17",
    `every 3rd ${everyThird.join(",")}`
  );

  const fromSunday = dates(7, "EVERY_DAY", "2026-12-13");
  assert(fromSunday[0] === "2026-12-14", "start on a non-cook day");
  assert(fromSunday.length === 6, "six cook days after Sunday");

  assertThrows(
    () => dates(1, "EVERY_DAY", "2026-12-13"),
    "NO_MEALS_IN_PACK"
  );
  const thrown = (() => {
    try {
      dates(1, "EVERY_DAY", "2026-12-13");
    } catch (err) {
      return err;
    }
    return null;
  })();
  assert(
    thrown.message === "No cooking days fall in this pack. Pick another start date.",
    thrown.message
  );

  const week = dates(7, "EVERY_DAY");
  assert(week.join(",") === "2026-12-07,2026-12-08,2026-12-09,2026-12-10,2026-12-11,2026-12-12", "7 days");
  const month = dates(30, "EVERY_DAY");
  assert(month.length === 26, `30 days got ${month.length}`);
  assert(month[0] === "2026-12-07" && month[month.length - 1] === "2027-01-05", "30 day window");
  assert(month.includes("2027-01-01"), "30 day window crosses the year");

  const mondays = generateDropDates({
    startDate: "2026-12-28",
    durationDays: 14,
    cookDays: [1],
    cadence: "EVERY_DAY",
  });
  assert(mondays.join(",") === "2026-12-28,2027-01-04", `year boundary ${mondays.join(",")}`);

  const acrossMonth = generateDropDates({
    startDate: "2026-01-30",
    durationDays: 7,
    cookDays: [1, 2, 3, 4, 5, 6, 7],
    cadence: "EVERY_DAY",
  });
  assert(acrossMonth[0] === "2026-01-30" && acrossMonth[6] === "2026-02-05", "crosses February");

  assert(
    nextDropDateAfter({ lastDate: "2026-12-12", cookDays: COOK_MON_SAT, cadence: "EVERY_DAY" }) ===
      "2026-12-14",
    "Saturday steps over Sunday"
  );
  assert(
    nextDropDateAfter({
      lastDate: "2026-12-12",
      cookDays: COOK_MON_SAT,
      cadence: "EVERY_2ND_DAY",
    }) === "2026-12-15",
    "step 2"
  );
  assert(
    nextDropDateAfter({
      lastDate: "2026-12-12",
      cookDays: COOK_MON_SAT,
      cadence: "EVERY_3RD_DAY",
    }) === "2026-12-16",
    "step 3"
  );

  const sub = { deliveryMinute: 13 * 60, noticeHours: 24 };
  const drop = { dropDate: "2026-12-09", status: "scheduled" };
  const cutoff = cutoffAt(sub, drop.dropDate);
  const delivery = istInstant(drop.dropDate, sub.deliveryMinute);
  assert(ymdFromDate(cutoff) === "2026-12-08", "24h cutoff is the previous day");
  assert(classifyChange(sub, drop, new Date(cutoff.getTime() - 1)) === "FREE", "1ms before cutoff");
  assert(classifyChange(sub, drop, cutoff) === "LATE", "at cutoff");
  assert(classifyChange(sub, drop, new Date(delivery.getTime() - 1)) === "LATE", "1ms before delivery");
  assert(classifyChange(sub, drop, delivery) === "LOCKED", "at delivery");
  assert(
    classifyChange(sub, { dropDate: "2026-12-09", status: "delivered" }, new Date(cutoff.getTime() - 1)) ===
      "LOCKED",
    "non-scheduled is locked"
  );

  const early = { deliveryMinute: 2 * 60, noticeHours: 6 };
  assert(
    ymdFromDate(cutoffAt(early, "2026-12-09")) === "2026-12-08",
    "6h before 02:00 is the previous day"
  );
  assert(ymdFromDate(cutoffAt({ deliveryMinute: 13 * 60, noticeHours: 12 }, "2026-12-09")) === "2026-12-09", "12h same day");
  assert(ymdFromDate(cutoffAt({ deliveryMinute: 13 * 60, noticeHours: 24 }, "2026-12-09")) === "2026-12-08", "24h previous day");
  assert(ymdFromDate(cutoffAt({ deliveryMinute: 13 * 60, noticeHours: 48 }, "2026-12-09")) === "2026-12-07", "48h two days earlier");
  assert(round2(6 * 100) === 600, "round2 pack total");

  console.log("subscription-schedule tests passed");
}

main();
