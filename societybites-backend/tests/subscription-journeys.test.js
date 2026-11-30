require("dotenv").config();

const http = require("http");
const express = require("express");
const prisma = require("../lib/prisma");
const { signToken } = require("../lib/jwt");
const { setSubscriptionsMode } = require("../lib/subscriptions/subscriptionSetting");
const { addDays, istInstant, todayYmd } = require("../lib/subscriptions/istTime");
const { classifyChange, round2 } = require("../lib/subscriptions/schedule");
const { reconcileSubscription } = require("../lib/subscriptions/subscriptionActions");
const listingRoutes = require("../routes/listings");
const orderRoutes = require("../routes/orders");
const mealPlanRoutes = require("../routes/mealPlans");
const paymentRoutes = require("../routes/payments");
const reviewRoutes = require("../routes/reviews");
const authRoutes = require("../routes/auth");
const adminRoutes = require("../routes/admin");
const subscriptionRoutes = require("../routes/subscriptions");
const sellerSubscriptionRoutes = require("../routes/sellerSubscriptions");

const MODE_KEY = "subscriptions_mode";

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

function jsonRequest(server, { method, path, token, body }) {
  const addr = server.address();
  return new Promise((resolve, reject) => {
    const payload = body === undefined ? null : Buffer.from(JSON.stringify(body));
    const req = http.request(
      {
        hostname: "127.0.0.1",
        port: addr.port,
        path,
        method,
        headers: {
          Accept: "application/json",
          ...(payload && {
            "Content-Type": "application/json",
            "Content-Length": String(payload.length),
          }),
          ...(token && { Authorization: `Bearer ${token}` }),
        },
      },
      (res) => {
        let data = "";
        res.on("data", (chunk) => {
          data += chunk;
        });
        res.on("end", () => {
          let json = null;
          try {
            json = data ? JSON.parse(data) : null;
          } catch (_err) {
            json = null;
          }
          resolve({ status: res.statusCode, json });
        });
      }
    );
    req.on("error", reject);
    if (payload) req.write(payload);
    req.end();
  });
}

function planBody(name) {
  return {
    name,
    description: "Rice, dal, one sabzi, two rotis",
    foodType: "VEG",
    pricePerMeal: 100,
    cookDays: [1, 2, 3, 4, 5, 6],
    deliveryMinute: 780,
    noticeHours: 24,
    durationsDays: [3, 7, 10],
    cadences: ["EVERY_DAY", "EVERY_2ND_DAY"],
    fulfilmentMethod: "pickup",
    maxSubscribers: 20,
    publish: true,
    dayMenu: {
      1: "Rajma",
      2: "Khichdi",
      3: "Chole",
      4: "Dal",
      5: "Paneer",
      6: "Mix veg",
    },
  };
}

async function safe(label, fn) {
  try {
    await fn();
  } catch (err) {
    console.error(`${label}: ${err.message}`);
  }
}

async function payBill(server, billId, buyerToken, sellerToken) {
  const marked = await jsonRequest(server, {
    method: "POST",
    path: `/payments/${billId}/mark-paid`,
    token: buyerToken,
    body: {},
  });
  assert(marked.status === 200, `mark-paid failed: ${JSON.stringify(marked.json)}`);
  const confirmed = await jsonRequest(server, {
    method: "POST",
    path: `/payments/${billId}/confirm`,
    token: sellerToken,
    body: {},
  });
  assert(confirmed.status === 200, `confirm failed: ${JSON.stringify(confirmed.json)}`);
  return confirmed;
}

function dateFor(kind, sub, used, now) {
  const today = todayYmd(now);
  for (let offset = -6; offset <= 24; offset += 1) {
    const dropDate = addDays(today, offset);
    if (used.has(dropDate)) continue;
    if (classifyChange(sub, { status: "scheduled", dropDate }, now) === kind) return dropDate;
  }
  throw new Error(`no ${kind} date`);
}

async function moveDrop(drop, dropDate, used) {
  if (used.has(dropDate)) throw new Error(`date taken ${dropDate}`);
  await prisma.subscriptionDrop.update({
    where: { id: drop.id },
    data: { dropDate },
  });
  used.delete(drop.dropDate);
  used.add(dropDate);
  drop.dropDate = dropDate;
}

async function runSlice5(ctx) {
  const {
    server,
    seller,
    buyer,
    societyA,
    societyB,
    stamp,
    userIds,
    sellerToken,
    buyerToken,
    otherToken,
    planId,
    secondPlanId,
    payAfter,
    choice,
  } = ctx;
  const now = new Date();
  const today = todayYmd(now);
  const packId = payAfter.id;

  async function loadPack() {
    const response = await jsonRequest(server, {
      method: "GET",
      path: `/subscriptions/${packId}`,
      token: buyerToken,
    });
    assert(response.status === 200, `pack detail ${response.status} ${JSON.stringify(response.json)}`);
    return response.json;
  }

  const first = await loadPack();
  assert(first.bill && first.bill.paymentStatus === "pending", "pay-after detail shows the bill");
  const freeDrop = first.drops.find((drop) => drop.status === "scheduled" && drop.classification === "FREE");
  assert(freeDrop, "a future meal is free to skip");
  const skipped = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/skip`,
    token: buyerToken,
    body: { dropDate: freeDrop.dropDate },
  });
  assert(skipped.status === 200, `free skip failed: ${JSON.stringify(skipped.json)}`);
  const skippedRow = skipped.json.drops.find((drop) => drop.id === freeDrop.id);
  const replacement = skipped.json.drops.find((drop) => drop.replacementForDropId === freeDrop.id);
  assert(skippedRow && skippedRow.status === "skipped", "free skip marks the meal skipped");
  assert(replacement && replacement.status === "scheduled", "free skip adds a replacement");
  const counted = skipped.json.drops.filter((drop) =>
    ["scheduled", "delivered", "skipped_late"].includes(drop.status)
  ).length;
  assert(counted === skipped.json.mealsTotal, "counted meals stay equal to mealsTotal");
  const undone = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/unskip`,
    token: buyerToken,
    body: { dropDate: freeDrop.dropDate },
  });
  assert(undone.status === 200, `undo failed: ${JSON.stringify(undone.json)}`);
  const restored = undone.json.drops.find((drop) => drop.id === freeDrop.id);
  assert(restored && restored.status === "scheduled", "undo puts the meal back");
  assert(
    !undone.json.drops.some((drop) => drop.replacementForDropId === freeDrop.id),
    "undo removes the replacement"
  );

  const used = new Set(undone.json.drops.map((drop) => drop.dropDate));
  const terms = {
    deliveryMinute: undone.json.deliveryMinute,
    noticeHours: undone.json.noticeHours,
  };
  const scheduled = undone.json.drops.filter((drop) => drop.status === "scheduled");
  const lateDrop = scheduled[0];
  const lockDrop = scheduled[1];
  const lateDate = dateFor("LATE", terms, used, now);
  await moveDrop(lateDrop, lateDate, used);
  const lateBlocked = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/skip`,
    token: buyerToken,
    body: { dropDate: lateDate },
  });
  assert(lateBlocked.status === 409, `late skip status ${lateBlocked.status}`);
  assert(
    lateBlocked.json && lateBlocked.json.code === "LATE_SKIP_NEEDS_CONFIRM",
    `late skip body ${JSON.stringify(lateBlocked.json)}`
  );
  const lateYes = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/skip`,
    token: buyerToken,
    body: { dropDate: lateDate, confirmLate: true },
  });
  assert(lateYes.status === 200, `confirmed late skip failed: ${JSON.stringify(lateYes.json)}`);
  const lateRow = lateYes.json.drops.find((drop) => drop.id === lateDrop.id);
  assert(lateRow && lateRow.status === "skipped_late", "late skip is skipped_late");
  assert(
    !lateYes.json.drops.some((drop) => drop.replacementForDropId === lateDrop.id),
    "late skip adds no replacement"
  );
  const lateUndo = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/unskip`,
    token: buyerToken,
    body: { dropDate: lateDate },
  });
  assert(lateUndo.status === 400 && lateUndo.json && lateUndo.json.code === "CANNOT_UNDO", "late skip cannot be undone");
  await moveDrop(lateDrop, addDays(today, -30), used);

  const lockedDate = dateFor("LOCKED", terms, used, now);
  await moveDrop(lockDrop, lockedDate, used);
  const locked = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/skip`,
    token: buyerToken,
    body: { dropDate: lockedDate },
  });
  assert(locked.status === 400 && locked.json && locked.json.code === "MEAL_LOCKED", "locked skip is refused");
  const holdDate = addDays(today, -1);
  if (lockDrop.dropDate !== holdDate) {
    await moveDrop(lockDrop, holdDate, used);
  }

  const fresh = await loadPack();
  const stillScheduled = fresh.drops.filter((drop) => drop.status === "scheduled" && drop.id !== lockDrop.id);
  assert(stillScheduled.length >= 2, "pause needs two meals");
  const pauseLate = stillScheduled[0];
  const pauseFree = stillScheduled[1];
  let pastCursor = addDays(today, -12);
  for (const drop of stillScheduled.slice(2)) {
    pastCursor = addDays(pastCursor, 1);
    await moveDrop(drop, pastCursor, used);
  }
  const pauseLateDate = dateFor("LATE", terms, used, now);
  const pauseFreeDate = dateFor("FREE", terms, used, now);
  await moveDrop(pauseLate, pauseLateDate, used);
  await moveDrop(pauseFree, pauseFreeDate, used);
  const fromDate = pauseLateDate < pauseFreeDate ? pauseLateDate : pauseFreeDate;
  const toDate = pauseLateDate < pauseFreeDate ? pauseFreeDate : pauseLateDate;
  const pauseBlocked = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/pause`,
    token: buyerToken,
    body: { fromDate, toDate },
  });
  assert(pauseBlocked.status === 409, `pause without confirm ${pauseBlocked.status}`);
  assert(
    pauseBlocked.json &&
      pauseBlocked.json.code === "LATE_SKIP_NEEDS_CONFIRM" &&
      pauseBlocked.json.lateDates.includes(pauseLateDate),
    `pause confirm body ${JSON.stringify(pauseBlocked.json)}`
  );
  const paused = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/pause`,
    token: buyerToken,
    body: { fromDate, toDate, confirmLate: true },
  });
  assert(paused.status === 200, `pause failed: ${JSON.stringify(paused.json)}`);
  assert(paused.json.skipped >= 1 && paused.json.skippedLate >= 1, "pause reports free and late meals");

  const afterPause = await loadPack();
  assert(afterPause.status === "active", "pause leaves the pack active");
  const deliverTarget = afterPause.drops.find((drop) => drop.id === lockDrop.id);
  assert(deliverTarget && deliverTarget.status === "scheduled", "a meal is ready for the seller");
  assert(
    afterPause.drops.some((drop) => drop.status === "scheduled" && drop.id !== deliverTarget.id),
    "another meal stays scheduled so the pack does not end"
  );
  const stranger = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/drops/${deliverTarget.id}/delivered`,
    token: otherToken,
  });
  assert(stranger.status === 403, "another seller cannot mark a meal delivered");
  if (deliverTarget.status === "scheduled") {
    const delivered = await jsonRequest(server, {
      method: "POST",
      path: `/subscriptions/${packId}/drops/${deliverTarget.id}/delivered`,
      token: sellerToken,
    });
    assert(delivered.status === 200, `delivered failed: ${JSON.stringify(delivered.json)}`);
    assert(
      delivered.json.drops.find((drop) => drop.id === deliverTarget.id).status === "delivered",
      "seller marks the meal delivered"
    );
  }
  const missed = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/drops/${deliverTarget.id}/missed`,
    token: sellerToken,
  });
  assert(missed.status === 200, `missed failed: ${JSON.stringify(missed.json)}`);
  const missedRow = missed.json.drops.find((drop) => drop.id === deliverTarget.id);
  assert(missedRow && missedRow.status === "missed", "missed replaces delivered");
  assert(
    missed.json.drops.some((drop) => drop.replacementForDropId === deliverTarget.id && drop.status === "scheduled"),
    "missed adds a replacement"
  );
  const kept = afterPause.drops.find(
    (drop) => drop.id !== deliverTarget.id && drop.dropDate <= today && drop.status === "delivered"
  );
  if (kept) {
    assert(kept.status === "delivered", "an earlier meal can stay delivered");
  }

  const beforeHoliday = await loadPack();
  let holidayDrop = beforeHoliday.drops.find((drop) => drop.status === "scheduled" && drop.dropDate >= today);
  if (!holidayDrop) {
    const movable = beforeHoliday.drops.find((drop) => drop.status === "scheduled");
    assert(movable, "holiday needs a scheduled meal");
    const holidayDate = dateFor("FREE", terms, new Set(beforeHoliday.drops.map((drop) => drop.dropDate)), now);
    await prisma.subscriptionDrop.update({
      where: { id: movable.id },
      data: { dropDate: holidayDate },
    });
    holidayDrop = { ...movable, dropDate: holidayDate };
  }
  const holiday = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${planId}/holiday`,
    token: sellerToken,
    body: { fromDate: holidayDrop.dropDate, toDate: holidayDrop.dropDate },
  });
  assert(holiday.status === 200, `holiday failed: ${JSON.stringify(holiday.json)}`);
  assert(holiday.json.subscriptions >= 1 && holiday.json.drops >= 1, "holiday skips the active pack");
  const afterHoliday = await loadPack();
  const holidayRow = afterHoliday.drops.find((drop) => drop.id === holidayDrop.id);
  assert(holidayRow && holidayRow.status === "skipped" && holidayRow.changedBy === "seller_holiday", "holiday skip");

  const board = await jsonRequest(server, {
    method: "GET",
    path: `/seller/subscriptions/board?date=${encodeURIComponent(deliverTarget.dropDate)}`,
    token: sellerToken,
  });
  assert(board.status === 200, `board failed: ${JSON.stringify(board.json)}`);
  assert(board.json.date === deliverTarget.dropDate, "board uses the requested date");
  assert(Array.isArray(board.json.plans) && board.json.tomorrow && Array.isArray(board.json.paymentsToConfirm), "board shape");
  const boardDrop = board.json.plans
    .flatMap((plan) => plan.drops)
    .find((drop) => drop.dropId === deliverTarget.id);
  assert(boardDrop && boardDrop.buyerName === "Fake Buyer" && boardDrop.status === "missed", "board shows the missed meal");

  const scheduledLeft = afterHoliday.drops.filter((drop) => drop.status === "scheduled");
  const todayDrop = scheduledLeft.find((drop) => drop.dropDate !== today);
  const taken = new Set(afterHoliday.drops.map((drop) => drop.dropDate));
  if (todayDrop && scheduledLeft.length >= 2 && !taken.has(today)) {
    await prisma.subscriptionDrop.update({
      where: { id: todayDrop.id },
      data: { dropDate: today },
    });
  }
  const cooked = await jsonRequest(server, {
    method: "POST",
    path: "/seller/subscriptions/deliver-today",
    token: sellerToken,
    body: { planId },
  });
  assert(cooked.status === 200 && Number.isInteger(cooked.json.delivered), "deliver today returns a count");
  if (todayDrop && scheduledLeft.length >= 2 && !taken.has(today)) {
    assert(cooked.json.delivered >= 1, "deliver today marks today's meals");
  }

  const statement = await jsonRequest(server, {
    method: "GET",
    path: `/subscriptions/${packId}/statement`,
    token: buyerToken,
  });
  assert(statement.status === 200 && statement.json.subscriptionId === packId, "statement opens");
  const mine = await jsonRequest(server, {
    method: "GET",
    path: "/subscriptions/mine",
    token: buyerToken,
  });
  assert(mine.status === 200 && mine.json.some((pack) => pack.id === packId), "my packs lists the pay-after pack");
  const hiddenPack = await jsonRequest(server, {
    method: "GET",
    path: `/subscriptions/${packId}`,
    token: otherToken,
  });
  assert(hiddenPack.status === 403, "a stranger cannot open the pack");

  const places = await jsonRequest(server, {
    method: "GET",
    path: "/auth/me/addresses",
    token: buyerToken,
  });
  assert(places.status === 200, `places failed: ${JSON.stringify(places.json)}`);
  const home = places.json.addresses.find((row) => row.selected);
  assert(home, "the current place is saved");
  const officeAdded = await jsonRequest(server, {
    method: "POST",
    path: "/auth/me/addresses",
    token: buyerToken,
    body: { label: "Office", societyId: societyB.id },
  });
  assert(officeAdded.status === 201, `office failed: ${JSON.stringify(officeAdded.json)}`);
  const office = officeAdded.json.addresses.find((row) => row.label === "Office");
  const towerAdded = await jsonRequest(server, {
    method: "POST",
    path: "/auth/me/addresses",
    token: buyerToken,
    body: { label: "Tower", societyId: societyA.id, block: "T", flatNumber: `T${stamp.slice(-6)}` },
  });
  assert(towerAdded.status === 201, `tower failed: ${JSON.stringify(towerAdded.json)}`);
  const tower = towerAdded.json.addresses.find((row) => row.label === "Tower");
  const blockedSociety = await jsonRequest(server, {
    method: "POST",
    path: `/auth/me/addresses/${office.id}/select`,
    token: buyerToken,
  });
  assert(blockedSociety.status === 409 && blockedSociety.json.code === "OPEN_SUBSCRIPTIONS", "open pack blocks a new society");
  const blockedFlat = await jsonRequest(server, {
    method: "POST",
    path: `/auth/me/addresses/${tower.id}/select`,
    token: buyerToken,
  });
  assert(blockedFlat.status === 409 && blockedFlat.json.code === "OPEN_SUBSCRIPTIONS", "open pack blocks a new flat");
  const samePlace = await jsonRequest(server, {
    method: "POST",
    path: `/auth/me/addresses/${home.id}/select`,
    token: buyerToken,
  });
  assert(samePlace.status === 200, "selecting the current place stays allowed");
  const stillHome = await prisma.user.findUnique({ where: { id: buyer.id } });
  assert(stillHome.societyId === societyA.id && stillHome.flatId == null, "blocked switches do not move the buyer");
  await setSubscriptionsMode("off");
  const blockedOff = await jsonRequest(server, {
    method: "POST",
    path: `/auth/me/addresses/${office.id}/select`,
    token: buyerToken,
  });
  assert(blockedOff.status === 409 && blockedOff.json.code === "OPEN_SUBSCRIPTIONS", "mode off still blocks a move");
  await setSubscriptionsMode("on");
  const moveBlocked = await jsonRequest(server, {
    method: "POST",
    path: "/auth/me/kitchen-move",
    token: sellerToken,
    body: {
      societyId: societyB.id,
      block: "B",
      flatNumber: `MV${stamp.slice(-6)}`,
      addressProofUrl: "https://example.com/address-proofs/kitchen-move.jpg",
    },
  });
  assert(moveBlocked.status === 409 && moveBlocked.json.code === "OPEN_SUBSCRIPTIONS", "open subscribers block a kitchen move");
  const sellerStill = await prisma.user.findUnique({ where: { id: seller.id } });
  assert(sellerStill.societyId === societyA.id, "a refused kitchen move does not change society");

  const clockPack = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${secondPlanId}/subscribe`,
    token: buyerToken,
    body: { ...choice, payTiming: "ADVANCE" },
  });
  assert(clockPack.status === 201, `clock pack failed: ${JSON.stringify(clockPack.json)}`);
  await payBill(server, clockPack.json.billOrderId, buyerToken, sellerToken);
  const clockDrops = await prisma.subscriptionDrop.findMany({
    where: { subscriptionId: clockPack.json.id },
    orderBy: { dropDate: "asc" },
  });
  let cursor = addDays(today, -20);
  for (const drop of clockDrops) {
    cursor = addDays(cursor, 1);
    await prisma.subscriptionDrop.update({
      where: { id: drop.id },
      data: { dropDate: cursor, status: "scheduled" },
    });
  }
  const settleAt = new Date(istInstant(addDays(cursor, 2), 0).getTime() + 1000);
  await reconcileSubscription(prisma, clockPack.json.id, settleAt);
  const ended = await prisma.subscription.findUnique({
    where: { id: clockPack.json.id },
    include: { drops: true },
  });
  assert(ended && ended.status === "ended", "reconcile ends a pack after the grace period");
  assert(ended.drops.every((drop) => drop.status === "delivered"), "reconcile auto-delivers past meals");

  const pendingPack = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${secondPlanId}/subscribe`,
    token: buyerToken,
    body: { ...choice, payTiming: "ADVANCE" },
  });
  assert(pendingPack.status === 201, `pending pack failed: ${JSON.stringify(pendingPack.json)}`);
  const pendingCancel = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${pendingPack.json.id}/cancel`,
    token: buyerToken,
    body: { reason: "Changed my mind" },
  });
  assert(pendingCancel.status === 200 && pendingCancel.json.status === "cancelled", "buyer cancels an unpaid pack");
  const pendingBill = await prisma.order.findUnique({ where: { id: pendingPack.json.billOrderId } });
  assert(pendingBill && pendingBill.status === "cancelled", "cancelling an unpaid pack cancels the bill");

  const paidPack = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${secondPlanId}/subscribe`,
    token: buyerToken,
    body: { ...choice, payTiming: "ADVANCE" },
  });
  assert(paidPack.status === 201, `paid pack failed: ${JSON.stringify(paidPack.json)}`);
  await payBill(server, paidPack.json.billOrderId, buyerToken, sellerToken);
  const paidCancel = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${paidPack.json.id}/cancel`,
    token: buyerToken,
    body: {},
  });
  assert(paidCancel.status === 200 && paidCancel.json.status === "cancelled", "buyer cancels a paid pack");
  const paidBill = await prisma.order.findUnique({ where: { id: paidPack.json.billOrderId } });
  assert(
    paidBill && paidBill.status === "completed" && paidBill.paymentStatus === "seller_confirmed",
    "a paid bill is left untouched"
  );
  const paidStatement = await jsonRequest(server, {
    method: "GET",
    path: `/subscriptions/${paidPack.json.id}/statement`,
    token: sellerToken,
  });
  assert(paidStatement.status === 200 && paidStatement.json.refundDue > 0, "a paid cancel shows a refund due");

  const originalTotal = payAfter.totalAmount;
  const payAfterCancel = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${packId}/cancel`,
    token: buyerToken,
    body: {},
  });
  assert(payAfterCancel.status === 200 && payAfterCancel.json.status === "cancelled", "buyer cancels the pay-after pack");
  const adjusted = await prisma.order.findUnique({ where: { id: payAfter.billOrderId } });
  const adjustedDrops = await prisma.subscriptionDrop.findMany({ where: { subscriptionId: packId } });
  const charged = adjustedDrops.filter((drop) =>
    ["delivered", "skipped_late", "scheduled"].includes(drop.status)
  ).length;
  if (!charged) {
    assert(adjusted.status === "cancelled", "a pay-after pack with nothing charged cancels the bill");
  } else {
    assert(adjusted.paymentStatus === "pending", "pay-after stays unpaid");
    assert(adjusted.total === round2(charged * payAfter.pricePerMeal), "pay-after bill matches charged meals");
    assert(adjusted.total < originalTotal, "pay-after bill is reduced");
  }

  const admin = await prisma.user.create({
    data: {
      phone: `+9174${stamp.slice(-8)}`,
      name: "Fake Admin",
      role: "super_admin",
      societyId: societyA.id,
    },
  });
  const extraBuyer = await prisma.user.create({
    data: {
      phone: `+9175${stamp.slice(-8)}`,
      name: "Fake Buyer Two",
      role: "buyer",
      societyId: societyA.id,
    },
  });
  const extraSeller = await prisma.user.create({
    data: {
      phone: `+9176${stamp.slice(-8)}`,
      name: "Fake Seller Two",
      role: "seller",
      societyId: societyA.id,
      upiId: "fake.extra@upi",
    },
  });
  userIds.push(admin.id, extraBuyer.id, extraSeller.id);
  await prisma.sellerFssai.create({ data: { userId: extraSeller.id, status: "APPROVED" } });
  const extraBuyerToken = signToken(extraBuyer);
  const extraSellerToken = signToken(extraSeller);
  const adminToken = signToken(admin);

  const extraOpen = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${secondPlanId}/subscribe`,
    token: extraBuyerToken,
    body: { ...choice, payTiming: "ADVANCE" },
  });
  assert(extraOpen.status === 201, `extra subscribe failed: ${JSON.stringify(extraOpen.json)}`);
  const extraDeleteBlocked = await jsonRequest(server, {
    method: "DELETE",
    path: "/auth/me",
    token: extraBuyerToken,
  });
  assert(
    extraDeleteBlocked.status === 409 && extraDeleteBlocked.json.code === "OPEN_SUBSCRIPTIONS",
    "an open pack blocks account deletion"
  );
  const extraBuyerStill = await prisma.user.findUnique({ where: { id: extraBuyer.id } });
  assert(extraBuyerStill.phone === extraBuyer.phone && extraBuyerStill.name === "Fake Buyer Two", "blocked deletion changes nothing");
  const extraCancelled = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${extraOpen.json.id}/cancel`,
    token: extraBuyerToken,
    body: {},
  });
  assert(extraCancelled.status === 200, "extra buyer can cancel");

  const extraPlan = await jsonRequest(server, {
    method: "POST",
    path: "/meal-plans",
    token: extraSellerToken,
    body: planBody(`Extra thali ${stamp}`),
  });
  assert(extraPlan.status === 201, `extra plan failed: ${JSON.stringify(extraPlan.json)}`);
  const extraSub = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${extraPlan.json.id}/subscribe`,
    token: extraBuyerToken,
    body: { ...choice, payTiming: "ADVANCE" },
  });
  assert(extraSub.status === 201, `extra seller subscribe failed: ${JSON.stringify(extraSub.json)}`);
  const sellerDeleteBlocked = await jsonRequest(server, {
    method: "DELETE",
    path: "/auth/me",
    token: extraSellerToken,
  });
  assert(
    sellerDeleteBlocked.status === 409 && sellerDeleteBlocked.json.code === "OPEN_SUBSCRIPTIONS",
    "open subscribers block seller deletion"
  );
  const extraSellerStill = await prisma.user.findUnique({ where: { id: extraSeller.id } });
  assert(extraSellerStill.phone === extraSeller.phone && extraSellerStill.name === "Fake Seller Two", "seller deletion was blocked");
  const extraSubCancel = await jsonRequest(server, {
    method: "POST",
    path: `/subscriptions/${extraSub.json.id}/cancel`,
    token: extraBuyerToken,
    body: {},
  });
  assert(extraSubCancel.status === 200, "extra subscriber can cancel");
  const sellerDeleted = await jsonRequest(server, {
    method: "DELETE",
    path: "/auth/me",
    token: extraSellerToken,
  });
  assert(sellerDeleted.status === 200 && sellerDeleted.json.success === true, "seller with no open pack can delete");
  const closedPlan = await prisma.mealPlan.findUnique({ where: { id: extraPlan.json.id } });
  assert(closedPlan && closedPlan.status === "closed", "deleting a seller closes open plans");

  const owed = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${planId}/subscribe`,
    token: buyerToken,
    body: { ...choice, payTiming: "PAY_AFTER" },
  });
  assert(owed.status === 201, `second pay-after failed: ${JSON.stringify(owed.json)}`);
  const owedDrops = await prisma.subscriptionDrop.findMany({ where: { subscriptionId: owed.json.id } });
  let owedCursor = addDays(today, -20);
  for (const drop of owedDrops) {
    owedCursor = addDays(owedCursor, 1);
    await prisma.subscriptionDrop.update({
      where: { id: drop.id },
      data: { dropDate: owedCursor, status: "scheduled" },
    });
  }
  await reconcileSubscription(
    prisma,
    owed.json.id,
    new Date(istInstant(addDays(owedCursor, 2), 0).getTime() + 1000)
  );
  const owedEnded = await prisma.subscription.findUnique({ where: { id: owed.json.id } });
  assert(owedEnded && owedEnded.status === "ended", "an unpaid pay-after pack can end");
  const owedDelete = await jsonRequest(server, {
    method: "DELETE",
    path: "/auth/me",
    token: buyerToken,
  });
  assert(owedDelete.status === 409 && owedDelete.json.code === "UNPAID_PACK_BILL", "an unpaid ended pack blocks deletion");
  await payBill(server, owed.json.billOrderId, buyerToken, sellerToken);

  const submitted = await jsonRequest(server, {
    method: "POST",
    path: "/auth/me/kitchen-move",
    token: sellerToken,
    body: {
      societyId: societyB.id,
      block: "B",
      flatNumber: `MV${stamp.slice(-6)}`,
      addressProofUrl: "https://example.com/address-proofs/kitchen-move.jpg",
    },
  });
  assert(submitted.status === 201, `kitchen move failed: ${submitted.status} ${JSON.stringify(submitted.json)}`);
  const moveId = submitted.json.move.id;
  const requirement = await prisma.appSetting.findUnique({ where: { key: "fssai_selling_requirement" } });
  const requirementOn = requirement && ["on", "true", "1"].includes(String(requirement.value || "").trim().toLowerCase());
  if (requirementOn) {
    await prisma.kitchenMove.update({
      where: { id: moveId },
      data: { fssaiStatus: "APPROVED" },
    });
  }
  const arrived = await jsonRequest(server, {
    method: "POST",
    path: `/meal-plans/${secondPlanId}/subscribe`,
    token: extraBuyerToken,
    body: { ...choice, payTiming: "ADVANCE" },
  });
  assert(arrived.status === 201, `subscriber after the move request failed: ${JSON.stringify(arrived.json)}`);
  const approveBlocked = await jsonRequest(server, {
    method: "POST",
    path: `/admin/kitchen-moves/${moveId}/approve`,
    token: adminToken,
  });
  assert(approveBlocked.status === 409 && approveBlocked.json.code === "OPEN_SUBSCRIPTIONS", "approve is blocked while a pack is open");
  const sellerUnmoved = await prisma.user.findUnique({ where: { id: seller.id } });
  assert(sellerUnmoved.societyId === societyA.id, "a blocked approve leaves the kitchen where it is");
  const arrivedCancel = await jsonRequest(server, {
    method: "POST",
    path: `/seller/subscriptions/${arrived.json.id}/cancel`,
    token: sellerToken,
    body: {},
  });
  assert(arrivedCancel.status === 200, "seller can cancel the new subscriber");
  const approved = await jsonRequest(server, {
    method: "POST",
    path: `/admin/kitchen-moves/${moveId}/approve`,
    token: adminToken,
  });
  assert(approved.status === 200, `approve failed: ${approved.status} ${JSON.stringify(approved.json)}`);
  const movedSeller = await prisma.user.findUnique({ where: { id: seller.id } });
  const movedPlan = await prisma.mealPlan.findUnique({
    where: { id: planId },
    include: { listing: true },
  });
  assert(movedSeller.societyId === societyB.id, "approve moves the seller");
  assert(movedPlan.societyId === societyB.id, "approve moves the meal plan");
  assert(movedPlan.listing.societyId === societyB.id, "approve moves the carrier listing");

  const switched = await jsonRequest(server, {
    method: "POST",
    path: `/auth/me/addresses/${office.id}/select`,
    token: buyerToken,
  });
  assert(switched.status === 200, `place switch after cancel failed: ${JSON.stringify(switched.json)}`);
  const movedBuyer = await prisma.user.findUnique({ where: { id: buyer.id } });
  assert(movedBuyer.societyId === societyB.id, "the buyer can change place after the pack ends");
}

async function main() {
  const stamp = String(Date.now());
  const societyA = await prisma.society.create({
    data: {
      name: `Fake Society ${stamp}`,
      city: "Bengaluru",
      inviteCode: `FA${stamp.slice(-8)}`,
    },
  });
  const societyB = await prisma.society.create({
    data: {
      name: `Fake Other Society ${stamp}`,
      city: "Bengaluru",
      inviteCode: `FB${stamp.slice(-8)}`,
    },
  });
  const seller = await prisma.user.create({
    data: {
      phone: `+9171${stamp.slice(-8)}`,
      name: "Fake Person",
      role: "seller",
      societyId: societyA.id,
      upiId: "fake.seller@upi",
    },
  });
  const buyer = await prisma.user.create({
    data: {
      phone: `+9172${stamp.slice(-8)}`,
      name: "Fake Buyer",
      role: "buyer",
      societyId: societyA.id,
    },
  });
  const other = await prisma.user.create({
    data: {
      phone: `+9173${stamp.slice(-8)}`,
      name: "Fake Neighbor",
      role: "seller",
      societyId: societyB.id,
      upiId: "fake.neighbor@upi",
    },
  });
  await prisma.sellerFssai.create({
    data: { userId: seller.id, status: "APPROVED" },
  });
  const userIds = [seller.id, buyer.id, other.id];
  const previousMode = await prisma.appSetting.findUnique({
    where: { key: MODE_KEY },
  });

  const app = express();
  app.use(express.json());
  app.use("/listings", listingRoutes);
  app.use("/orders", orderRoutes);
  app.use("/meal-plans", mealPlanRoutes);
  app.use("/payments", paymentRoutes);
  app.use("/reviews", reviewRoutes);
  app.use("/auth", authRoutes);
  app.use("/admin", adminRoutes);
  app.use("/subscriptions", subscriptionRoutes);
  app.use("/seller/subscriptions", sellerSubscriptionRoutes);
  app.use((err, _req, res, _next) => {
    const statusCode = err.statusCode || 500;
    const payload = {
      error: statusCode === 500 ? "Internal server error" : err.message,
    };
    if (typeof err.code === "string" && err.code && !/^P\d/.test(err.code)) {
      payload.code = err.code;
    }
    if (err.dropDate) payload.dropDate = err.dropDate;
    if (err.cutoffAt) payload.cutoffAt = err.cutoffAt;
    if (Array.isArray(err.lateDates)) payload.lateDates = err.lateDates;
    if (Array.isArray(err.freeDates)) payload.freeDates = err.freeDates;
    if (statusCode === 500) {
      console.error(err.code || err.name, err.message);
    }
    res.status(statusCode).json(payload);
  });
  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));

  const sellerToken = signToken(seller);
  const buyerToken = signToken(buyer);
  const otherToken = signToken(other);

  try {
    await setSubscriptionsMode("off");
    const blocked = await jsonRequest(server, {
      method: "POST",
      path: "/meal-plans",
      token: sellerToken,
      body: planBody(`Lunch thali ${stamp}`),
    });
    assert(blocked.status === 403, `mode off must be 403, got ${blocked.status}`);
    assert(
      blocked.json && blocked.json.code === "SUBSCRIPTIONS_OFF",
      `mode off code: ${JSON.stringify(blocked.json)}`
    );
    const noneYet = await prisma.mealPlan.count({ where: { sellerId: seller.id } });
    assert(noneYet === 0, "mode off must not create a plan");

    await setSubscriptionsMode("on");
    const created = await jsonRequest(server, {
      method: "POST",
      path: "/meal-plans",
      token: sellerToken,
      body: planBody(`Lunch thali ${stamp}`),
    });
    assert(created.status === 201, `create failed: ${JSON.stringify(created.json)}`);
    assert(!Object.prototype.hasOwnProperty.call(created.json, "listingId"), "buyer and seller plan JSON hides listingId");
    assert(created.json.status === "open", "publish creates an open plan");
    assert(created.json.activeSubscribers === 0, "new plan has no subscribers");
    assert(created.json.seatsLeft === 20, "seats left uses the cap");

    const stored = await prisma.mealPlan.findUnique({
      where: { id: created.json.id },
      include: { listing: true },
    });
    assert(stored && stored.listing, "plan row exists");
    assert(stored.listing.catalogType === "PLAN", "carrier catalog is PLAN");
    assert(stored.listing.status === "inactive", "carrier status stays inactive");
    assert(stored.listing.sellerId === seller.id, "carrier seller is the JWT user");
    assert(stored.societyId === societyA.id, "plan society comes from the JWT user");
    const carrierId = stored.listingId;

    const mine = await jsonRequest(server, {
      method: "GET",
      path: "/meal-plans/mine",
      token: sellerToken,
    });
    assert(mine.status === 200, "mine failed");
    assert(mine.json.canCreate === true, "seller can create while mode is on");
    assert(mine.json.planPayTiming === "ADVANCE_ONLY", "default pay timing");
    assert(
      mine.json.plans.some((plan) => plan.id === created.json.id),
      "mine lists the new plan"
    );

    const sameSociety = await jsonRequest(server, {
      method: "GET",
      path: "/meal-plans",
      token: buyerToken,
    });
    assert(sameSociety.status === 200, "buyer browse failed");
    assert(
      sameSociety.json.some((plan) => plan.id === created.json.id),
      "same-society buyer sees the open plan"
    );
    assert(
      !sameSociety.json.some((plan) => Object.prototype.hasOwnProperty.call(plan, "listingId")),
      "browse JSON hides listingId"
    );

    const ownBrowse = await jsonRequest(server, {
      method: "GET",
      path: "/meal-plans",
      token: sellerToken,
    });
    assert(
      ownBrowse.json.some((plan) => plan.id === created.json.id),
      "seller browse includes the seller's own plan"
    );

    const otherSociety = await jsonRequest(server, {
      method: "GET",
      path: "/meal-plans",
      token: otherToken,
    });
    assert(otherSociety.status === 200, "other society browse failed");
    assert(
      !otherSociety.json.some((plan) => plan.id === created.json.id),
      "different-society buyer does not see the plan"
    );
    const otherGet = await jsonRequest(server, {
      method: "GET",
      path: `/meal-plans/${created.json.id}`,
      token: otherToken,
    });
    assert(otherGet.status === 404, "different society get is 404");

    const sellerList = await jsonRequest(server, {
      method: "GET",
      path: `/listings?sellerId=${seller.id}&catalogType=all&status=inactive`,
      token: sellerToken,
    });
    assert(sellerList.status === 200, `seller listings failed: ${JSON.stringify(sellerList.json)}`);
    assert(
      !sellerList.json.some((listing) => listing.id === carrierId),
      "carrier is hidden from the seller catalogType=all list"
    );
    const buyerList = await jsonRequest(server, {
      method: "GET",
      path: `/listings?sellerId=${seller.id}&catalogType=all&status=inactive`,
      token: buyerToken,
    });
    assert(
      !buyerList.json.some((listing) => listing.id === carrierId),
      "carrier is hidden from buyer listings"
    );

    const ordered = await jsonRequest(server, {
      method: "POST",
      path: "/orders",
      token: buyerToken,
      body: {
        paymentMethod: "upi",
        items: [{ listingId: carrierId, quantity: 1 }],
      },
    });
    assert(ordered.status === 400, `plan order status ${ordered.status}`);
    assert(
      ordered.json && ordered.json.code === "PLAN_NOT_ORDERABLE",
      `plan order body: ${JSON.stringify(ordered.json)}`
    );

    const generic = await jsonRequest(server, {
      method: "POST",
      path: "/listings",
      token: sellerToken,
      body: {
        name: `Not a plan ${stamp}`,
        price: 50,
        foodType: "VEG",
        catalogType: "PLAN",
      },
    });
    assert(generic.status === 400, "POST /listings must reject PLAN");

    const patched = await jsonRequest(server, {
      method: "PATCH",
      path: `/listings/${carrierId}`,
      token: sellerToken,
      body: { name: "Should not stick" },
    });
    assert(patched.status === 400, `carrier patch status ${patched.status}`);
    assert(patched.json && patched.json.code === "PLAN_CARRIER", "carrier patch code");
    const removed = await jsonRequest(server, {
      method: "DELETE",
      path: `/listings/${carrierId}`,
      token: sellerToken,
    });
    assert(removed.status === 400, `carrier delete status ${removed.status}`);
    assert(removed.json && removed.json.code === "PLAN_CARRIER", "carrier delete code");
    const still = await prisma.listing.findUnique({ where: { id: carrierId } });
    assert(still && still.name === `Lunch thali ${stamp}`, "carrier name unchanged");
    assert(still.catalogType === "PLAN" && still.status === "inactive", "carrier row unchanged");

    const edited = await jsonRequest(server, {
      method: "PATCH",
      path: `/meal-plans/${created.json.id}`,
      token: sellerToken,
      body: { name: `Dinner thali ${stamp}`, pricePerMeal: 120 },
    });
    assert(edited.status === 200, `edit failed: ${JSON.stringify(edited.json)}`);
    assert(edited.json.name === `Dinner thali ${stamp}`, "edit returns the new name");
    const editedRow = await prisma.listing.findUnique({ where: { id: carrierId } });
    assert(editedRow.name === `Dinner thali ${stamp}`, "edit syncs the carrier name");
    assert(editedRow.price === 120, "edit syncs the carrier price");
    assert(editedRow.status === "inactive" && editedRow.catalogType === "PLAN", "edit keeps the carrier");

    const otherEdit = await jsonRequest(server, {
      method: "PATCH",
      path: `/meal-plans/${created.json.id}`,
      token: otherToken,
      body: { name: "Stolen plan" },
    });
    assert(otherEdit.status === 403, "another seller cannot edit the plan");

    const startDate = addDays(todayYmd(new Date()), 2);
    const choice = { cadence: "EVERY_DAY", durationDays: 7, startDate };
    const quote = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${created.json.id}/quote`,
      token: buyerToken,
      body: choice,
    });
    assert(quote.status === 200, `quote failed: ${JSON.stringify(quote.json)}`);
    assert(quote.json.canPayAfter === false, "a first buyer cannot pay after");
    assert(quote.json.mealsTotal > 0, "quote includes meals");
    assert(
      quote.json.totalAmount === quote.json.mealsTotal * 120,
      `quote total ${quote.json.totalAmount}`
    );

    const payAfterFirst = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${created.json.id}/subscribe`,
      token: buyerToken,
      body: { ...choice, payTiming: "PAY_AFTER" },
    });
    assert(payAfterFirst.status === 400, `first pay-after status ${payAfterFirst.status}`);
    assert(
      payAfterFirst.json && payAfterFirst.json.code === "PAY_AFTER_NOT_ALLOWED",
      `first pay-after body ${JSON.stringify(payAfterFirst.json)}`
    );

    const subscribed = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${created.json.id}/subscribe`,
      token: buyerToken,
      body: { ...choice, payTiming: "ADVANCE" },
    });
    assert(subscribed.status === 201, `subscribe failed: ${JSON.stringify(subscribed.json)}`);
    assert(subscribed.json.status === "pending_payment", "advance pack waits for payment");
    assert(subscribed.json.billOrderId, "subscribe returns the bill id");
    assert(subscribed.json.drops.length === quote.json.mealsTotal, "drops match the quote");
    const bill = await prisma.order.findUnique({
      where: { id: subscribed.json.billOrderId },
      include: { items: true },
    });
    assert(bill && bill.type === "subscription_pack", "bill type");
    assert(bill.status === "accepted", "bill is accepted");
    assert(bill.paymentMethod === "upi", "bill is UPI");
    assert(bill.paymentProvider === "direct_upi", "bill is direct UPI");
    assert(bill.total === quote.json.totalAmount, "bill total matches the quote");
    assert(bill.items.length === 1 && bill.items[0].quantity === quote.json.mealsTotal, "bill item quantity");
    assert(bill.items[0].listingId === carrierId, "bill item is the carrier");

    function listedIds(payload) {
      const rows = Array.isArray(payload) ? payload : payload && payload.orders;
      return (rows || []).map((order) => order.id);
    }
    const buyerOrders = await jsonRequest(server, {
      method: "GET",
      path: "/orders?role=buyer",
      token: buyerToken,
    });
    assert(buyerOrders.status === 200, "buyer orders failed");
    assert(!listedIds(buyerOrders.json).includes(bill.id), "bill is hidden from buyer orders");
    const sellerOrders = await jsonRequest(server, {
      method: "GET",
      path: "/orders?role=seller",
      token: sellerToken,
    });
    assert(sellerOrders.status === 200, "seller orders failed");
    assert(!listedIds(sellerOrders.json).includes(bill.id), "bill is hidden from the seller order list");
    const kitchen = await jsonRequest(server, {
      method: "GET",
      path: "/orders?role=seller&scope=active",
      token: sellerToken,
    });
    assert(kitchen.status === 200, "kitchen scope failed");
    assert(!listedIds(kitchen.json).includes(bill.id), "bill is hidden from the kitchen scope");
    const opened = await jsonRequest(server, {
      method: "GET",
      path: `/orders/${bill.id}`,
      token: buyerToken,
    });
    assert(opened.status === 200 && opened.json.type === "subscription_pack", "bill is readable by id");

    const again = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${created.json.id}/subscribe`,
      token: buyerToken,
      body: { ...choice, payTiming: "ADVANCE" },
    });
    assert(again.status === 409, `second subscribe status ${again.status}`);
    assert(
      again.json && again.json.code === "ALREADY_SUBSCRIBED",
      `second subscribe body ${JSON.stringify(again.json)}`
    );

    const marked = await jsonRequest(server, {
      method: "POST",
      path: `/payments/${bill.id}/mark-paid`,
      token: buyerToken,
      body: {},
    });
    assert(marked.status === 200, `mark-paid failed: ${JSON.stringify(marked.json)}`);
    const confirmed = await jsonRequest(server, {
      method: "POST",
      path: `/payments/${bill.id}/confirm`,
      token: sellerToken,
      body: {},
    });
    assert(confirmed.status === 200, `confirm failed: ${JSON.stringify(confirmed.json)}`);
    assert(confirmed.json.status === "completed", "confirm completes the pack bill");
    const active = await prisma.subscription.findUnique({
      where: { id: subscribed.json.id },
      include: { drops: true },
    });
    assert(active && active.status === "active", "payment activates the pack");
    assert(active.drops.length === quote.json.mealsTotal, "activated pack still has its drops");
    const paidBill = await prisma.order.findUnique({ where: { id: bill.id } });
    assert(
      paidBill.status === "completed" && paidBill.paymentStatus === "seller_confirmed",
      "bill is completed and confirmed"
    );

    await prisma.subscription.update({
      where: { id: active.id },
      data: { status: "ended", endedAt: new Date() },
    });
    const payAfterAdvanceOnly = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${created.json.id}/subscribe`,
      token: buyerToken,
      body: { ...choice, payTiming: "PAY_AFTER" },
    });
    assert(payAfterAdvanceOnly.status === 400, "pay-after stays off for an advance-only seller");
    assert(
      payAfterAdvanceOnly.json && payAfterAdvanceOnly.json.code === "PAY_AFTER_NOT_ALLOWED",
      `advance-only pay-after body ${JSON.stringify(payAfterAdvanceOnly.json)}`
    );

    await prisma.user.update({
      where: { id: seller.id },
      data: { planPayTiming: "ALLOW_PAY_AFTER" },
    });
    const payAfter = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${created.json.id}/subscribe`,
      token: buyerToken,
      body: { ...choice, payTiming: "PAY_AFTER" },
    });
    assert(payAfter.status === 201, `pay-after failed: ${JSON.stringify(payAfter.json)}`);
    assert(payAfter.json.status === "active", "pay-after starts active");
    const payAfterBill = await prisma.order.findUnique({
      where: { id: payAfter.json.billOrderId },
    });
    assert(
      payAfterBill && payAfterBill.paymentStatus === "pending" && payAfterBill.status === "accepted",
      "pay-after bill stays unpaid"
    );

    const secondPlan = await jsonRequest(server, {
      method: "POST",
      path: "/meal-plans",
      token: sellerToken,
      body: planBody(`Second thali ${stamp}`),
    });
    assert(secondPlan.status === 201, "second plan failed");
    const unpaidBlocked = await jsonRequest(server, {
      method: "POST",
      path: `/meal-plans/${secondPlan.json.id}/subscribe`,
      token: buyerToken,
      body: { ...choice, payTiming: "PAY_AFTER" },
    });
    assert(unpaidBlocked.status === 400, "an unpaid pack blocks another pay-after");
    assert(
      unpaidBlocked.json && unpaidBlocked.json.code === "PAY_AFTER_NOT_ALLOWED",
      `unpaid pay-after body ${JSON.stringify(unpaidBlocked.json)}`
    );

    await runSlice5({
      server,
      seller,
      buyer,
      societyA,
      societyB,
      stamp,
      userIds,
      sellerToken,
      buyerToken,
      otherToken,
      planId: created.json.id,
      secondPlanId: secondPlan.json.id,
      payAfter: payAfter.json,
      choice,
    });

    const statusBlocked = await jsonRequest(server, {
      method: "PATCH",
      path: `/orders/${bill.id}/status`,
      token: buyerToken,
      body: { status: "cancelled" },
    });
    assert(statusBlocked.status === 400, `bill status patch ${statusBlocked.status}`);
    assert(
      statusBlocked.json && statusBlocked.json.code === "SUBSCRIPTION_BILL",
      `bill status body ${JSON.stringify(statusBlocked.json)}`
    );
    const reviewed = await jsonRequest(server, {
      method: "POST",
      path: "/reviews",
      token: buyerToken,
      body: { orderId: bill.id, listingId: carrierId, rating: 5 },
    });
    assert(reviewed.status === 400, `review status ${reviewed.status}`);
    assert(
      reviewed.json && reviewed.json.error === "Meal plan packs cannot be reviewed yet.",
      `review body ${JSON.stringify(reviewed.json)}`
    );

    const paused = await jsonRequest(server, {
      method: "PATCH",
      path: `/meal-plans/${created.json.id}/status`,
      token: sellerToken,
      body: { status: "paused" },
    });
    assert(paused.status === 200 && paused.json.status === "paused", "seller can pause");
    const hidden = await jsonRequest(server, {
      method: "GET",
      path: "/meal-plans",
      token: buyerToken,
    });
    assert(
      !hidden.json.some((plan) => plan.id === created.json.id),
      "paused plan leaves buyer browse"
    );
    const closed = await jsonRequest(server, {
      method: "PATCH",
      path: `/meal-plans/${created.json.id}/status`,
      token: sellerToken,
      body: { status: "closed" },
    });
    assert(closed.status === 200 && closed.json.status === "closed", "seller can close");
    const reopened = await jsonRequest(server, {
      method: "PATCH",
      path: `/meal-plans/${created.json.id}/status`,
      token: sellerToken,
      body: { status: "open" },
    });
    assert(reopened.status === 400, "closed plan cannot reopen");

    const buyerDeleted = await jsonRequest(server, {
      method: "DELETE",
      path: "/auth/me",
      token: buyerToken,
    });
    assert(buyerDeleted.status === 200 && buyerDeleted.json.success === true, "buyer can delete after the bill is paid");
    const deletedBuyer = await prisma.user.findUnique({ where: { id: buyer.id } });
    assert(String(deletedBuyer.phone).startsWith("deleted_"), "deletion anonymises the buyer");

    console.log("subscription journey steps 1 to 20 passed");
  } finally {
    await new Promise((resolve) => server.close(resolve));
    await safe("subscriptions", () =>
      prisma.subscription.deleteMany({
        where: {
          OR: [{ buyerId: { in: userIds } }, { sellerId: { in: userIds } }],
        },
      })
    );
    await safe("meal plans", () =>
      prisma.mealPlan.deleteMany({ where: { sellerId: { in: userIds } } })
    );
    await safe("orders", () =>
      prisma.order.deleteMany({ where: { buyerId: { in: userIds } } })
    );
    await safe("listings", () =>
      prisma.listing.deleteMany({ where: { sellerId: { in: userIds } } })
    );
    await safe("audit", () =>
      prisma.auditLog.deleteMany({ where: { adminId: { in: userIds } } })
    );
    await safe("users", () => prisma.user.deleteMany({ where: { id: { in: userIds } } }));
    await safe("flats", () =>
      prisma.flat.deleteMany({ where: { societyId: { in: [societyA.id, societyB.id] } } })
    );
    await safe("societies", () =>
      prisma.society.deleteMany({ where: { id: { in: [societyA.id, societyB.id] } } })
    );
    await safe("mode", async () => {
      if (previousMode) {
        await prisma.appSetting.update({
          where: { key: MODE_KEY },
          data: { value: previousMode.value },
        });
      } else {
        await prisma.appSetting.deleteMany({ where: { key: MODE_KEY } });
      }
    });
    await prisma.$disconnect();
  }
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error(err);
    process.exit(1);
  });
