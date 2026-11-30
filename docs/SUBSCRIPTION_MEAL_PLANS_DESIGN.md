# Meal plans (food subscriptions): design for implementation

**Status: design only. No application code, no migration, nothing committed.** Everything in this page describes what to build. None of it is in the source yet. Do not describe it as shipped in `PROJECT_STATUS.md` until it is.

**Audience:** a coding LLM (Grok) that will implement this. The owner made every product decision below. Do not reopen them. Where this page says "decided", build it that way. Where it says "Grok decides", pick the simplest option that fits the existing code.

**Before you write code**, read `AGENTS.md`, `docs/LATEST_HANDOVER.md`, `docs/ARCHITECTURE.md`, and this page end to end. The code wins over older docs. Facts below were checked against the source on 27 November 2026. Re-check a line number before you edit near it; files move.

Product name is SocietyEats. Repo and backend folder are still `societybites`.

---

## 1. What we are building

A seller offers a **meal plan**: a fixed portion of food (for example "Lunch thali: rice, dal, one sabzi, two rotis") at a price per meal, cooked on set weekdays at a set time. A buyer in the same society **subscribes** to a **pack** of a fixed length (3, 7 or 10 days) at a **cadence** (every day, every 2nd day, every 3rd day). The buyer pays for the whole pack with the same direct UPI flow orders use today. The buyer sees a small day grid. They can skip or pause days before a cutoff. Skipped days move the pack's end date out. The seller sees who to cook for today and ticks meals as delivered.

There is **no wallet**. A pack is a fixed purchase. A read-only **pack statement** shows the pack value being used up, like a ledger.

### Goals

1. Simple for a home cook to set up in one screen.
2. Reuse the existing UPI payment, QR, mark-paid, seller-confirm, payment reminder, and order chat. Do not build a second payment path.
3. Server enforces every rule in IST. The app is not a security boundary.
4. Extendable without a rewrite (section 17), but v1 stays small.
5. Off by default behind an admin switch.

### Non-goals for v1 (do not build)

Wallet or balance top-up. Instalments. Pay-each-day. Pack discounts or coupons on packs. Seller approval of a subscription, a skip, or a pause. Automatic UPI mandate. Partner (Prorouting) delivery for plans. Buyers outside the plan's society. Custom weekday picking by the buyer. Variants or add-ons on a plan. WhatsApp messages for plans. Refund automation (refunds happen outside the system, over chat). Platform fee on packs. External cron SaaS or a second worker process (v1 uses an in-process interval in the API, see D14).

---

## 2. Decisions (settled, do not reopen)

| # | Decision |
|---|---|
| D1 | A pack is bought once. No wallet. |
| D2 | Pack lengths are **3, 7, 10 calendar days**. The seller chooses which of these to offer on each plan. The allowed list is fixed in code (`DURATIONS` in `mealPlanInput.js`). It is not an admin-portal setting. |
| D3 | Cadence is a fixed set: `EVERY_DAY`, `EVERY_2ND_DAY`, `EVERY_3RD_DAY`. The seller chooses which to offer. Counting is over the plan's cook days, not calendar days. |
| D4 | Price is **per meal**, set by the seller. Pack total = meals in the pack × price per meal. No discount in v1. |
| D5 | **Seller-wide payment timing** `planPayTiming`: `ADVANCE_ONLY` (default) or `ALLOW_PAY_AFTER`. New buyers always pay in advance. A buyer may pay after the pack only with a seller who allows it, only if the buyer has finished and paid a previous pack with that seller, and only if the buyer has no unpaid pack bill with that seller. |
| D6 | One rule for every skip, pause, and seller miss: the **end date moves out**. The buyer always receives exactly the meals they bought. |
| D7 | Each plan has a **notice period** the seller picks from 6, 12, 24, 48 hours. Cutoff for a meal = delivery time minus notice period, in IST. Before cutoff a skip or pause is free. After cutoff it is allowed only if the buyer confirms, and the meal is **still charged** (no replacement meal added). |
| D8 | **No approval workflow.** A skip or pause before cutoff just happens. The seller gets a push. |
| D9 | Refunds are **outside the system**. The statement shows "refund due" when a paid pack is cancelled with unused meals. Buyer and seller settle over order chat. |
| D10 | The pack bill is a real `Order` of a new `type = "subscription_pack"`. UPI ID, QR, mark-paid, seller confirm, payment reminder, chat, reconciliation, and insights all keep working. |
| D11 | A plan is a `Listing` row with new `catalogType = "PLAN"` (a **carrier**) plus a one-to-one `MealPlan` row. The carrier exists only because `OrderItem.listingId` and seller lookup (`item.listing.sellerId`) are required by every payment and order path. |
| D12 | `PLAN` is added **only** to the schema comment and to new code. Do **not** add it to `CATALOG_TYPES` in `lib/listingCatalog.js`. The generic `POST /listings` and `PATCH /listings/:id/catalog-type` must keep rejecting it. Plans are created only through `POST /meal-plans`. |
| D13 | Seller creates plans in a **separate Flutter screen** (`CreateMealPlanScreen`), reached by a fourth card on `add_listing_type_screen.dart`. Not inside `AddListingScreen` (that screen is listing-specific and very large). Reuse its image-upload widget or helper only. |
| D14 | **In-process reconcile cron** in the API process (same pattern as the rate-limit `setInterval`). Runs on a fixed interval, calls the same idempotent `reconcileSubscription` used on reads. Lazy reconcile on reads **also stays** as a safety net. No external cron vendor, no second worker. See section 7.15. |
| D15 | Same society only in v1. Buyer's `societyId` must equal the plan's `societyId`. Both pickup and seller-delivery plans work. No delivery charge (price per meal is all-in). |
| D16 | Kill switch: `AppSetting` keys `subscriptions_mode` (`off` default, `allowlist`, `on`) and `subscriptions_allowlist`. Turning it off blocks new plans and new subscriptions only. Running subscriptions keep working because the buyer has already paid. The reconcile job **keeps running** when the switch is off (running packs must still settle). |
| D17 | Pack bills are always UPI, always `paymentProvider = "direct_upi"`, and ignore the seller's `paymentPreference` (cash and the `COD_IN_SOCIETY_UPI_OUTSIDE` rule do not apply). Cashfree is never used for packs in v1. |
| D18 | **Pay-after stays in v1** as D5. Seller may set `planPayTiming = ALLOW_PAY_AFTER`. The subscribe UI offers "Pay after my pack" only when the quote returns `canPayAfter: true`. No hard due date in v1; when a pay-after pack ends unpaid, reconcile sends `subscription_ended` once and the unpaid banner remains. |
| D19 | **Pack revenue insights in v1.** Extend the existing seller insights payload (`GET /orders/seller/insights` via `lib/sellerInsights.js`) with a `mealPlans` block: cash collected on packs, meals delivered value in the range, outstanding pay-after, refund due. Dish `summary.sales` stays dish-only; pack cash is not double-counted into dish sales. See section 10.5. |
| D20 | **Move and delete are blocked while a pack is open.** "Open" means a `Subscription` in `pending_payment` or `active`. Blocked for: a **buyer** switching to a different saved place (`selectBuyerAddress`) or deleting their account; a **seller** submitting a kitchen move, an admin approving one, or the seller deleting their account (the seller side counts subscribers on any of their plans). The server answers 409 `OPEN_SUBSCRIPTIONS` with a plain message that tells the person to end the pack first. Always on: not gated by `subscriptions_mode`, because running packs exist even when the switch is off. Pausing does **not** unblock, because a pause only skips days and the pack stays `active`. See section 9.7. |
| D21 | **Payment screen copy for pack bills is required in v1.** `PaymentScreen` must read correctly for `type = "subscription_pack"`: meal plan wording, no pickup wording, and after "I've paid" it returns to the pack, not to Orders. See section 12.9. |
| D22 | **Every new screen must look like the existing app.** No new theme, palette, font, package, bottom tab, or navigation structure. Build from the existing pre-order screens and shared widgets, using the existing colours. The mockups show structure and wording only. See section 12.11. |
| D23 | **Each cook day has its own dish name.** The plan name and description stay the common plate ("Rice, one curry, three chapatis"). The seller writes a short dish for each selected cook day ("Monday: rajma", "Tuesday: khichdi"). That week repeats. A buyer sees the full week on the plan, and the quote lists the actual dishes on the dates in their pack. See section 7.17. |

---

## 3. Glossary

- **Plan**: what the seller sells. `Listing` (carrier) + `MealPlan`.
- **Subscription**: one buyer's pack of a plan.
- **Drop**: one meal on one date inside a subscription. A row in `SubscriptionDrop`.
- **Bill**: the `Order` (type `subscription_pack`) that carries the pack's money.
- **Counted meal**: a drop with status `scheduled`, `delivered`, or `skipped_late`. It uses one meal of the pack.
- **Replacement drop**: a drop appended at the end because a meal was skipped before cutoff, skipped by the seller, or missed.
- **Cook day**: ISO weekday (1 Mon … 7 Sun) the seller cooks this plan.
- **IST**: `Asia/Kolkata`, UTC+05:30, no daylight saving. All dates are IST calendar dates.

---

## 4. How this fits the existing code (verified)

| Area | Fact in source | What this means for the design |
|---|---|---|
| Order statuses | `VALID_STATUSES`, `RETIRED_STATUSES`, `TRANSITIONS` in `routes/orders.js`. `preparing` and `picked_up` retired. | Do not add statuses. The bill uses `accepted` then `completed`, `cancelled` only. |
| Order create | `POST /orders` in `routes/orders.js` (~line 780 to 1340). `orderType` is `pre_order` or `regular`. Rejects `catalogType === "PREORDER"` for regular orders (~line 902). | Add a `PLAN` guard here (section 9.3). The bill is **not** made through this route. |
| Order id | `generateOrderNumber()` in `utils/orderNumber.js`. | Reuse for the bill. |
| Payment | `routes/payments.js`: `mark-paid` needs `paymentMethod === "upi"`, status in `accepted`, `preparing`, `ready`, `paymentStatus === "pending"`. `confirm` needs seller and `buyer_marked_paid`, sets `seller_confirmed`. `POST /payments/:orderId/checkout` calls `beginCheckout`. | The bill must be `accepted` + `upi` + `pending` to be payable. Add one hook after `confirm` (section 9.2). |
| Payment provider | `lib/payments/providers.js` has `DIRECT_UPI = "direct_upi"`. `Order.paymentProvider` is "locked when checkout starts". | Set `paymentProvider = DIRECT_UPI` at bill creation so a later Cashfree switch cannot touch it (D17). |
| Seller lists | `lib/sellerOrderList.js`, `sellerOrdersBaseWhere(sellerId, status)` is the single base filter for kitchen order scopes. | Exclude `subscription_pack` there (section 9.4). One place. |
| Buyer list | `GET /orders` buyer branch in `routes/orders.js` (~line 368). | Exclude `subscription_pack` there. |
| Reviews | `routes/reviews.js` ~line 100 requires `order.status === "completed"`. | Reject `subscription_pack` orders. |
| Chat | `GET/POST /orders/:id/messages` check participants only, no status gate. | Chat on the bill keeps working after it completes. Use it for refunds. |
| Push | `utils/notifications.js`: `sendToUser(userId, {title, body, notificationType, orderId, extra, urgent})` needs an `orderId`. `notifyAsync` and `flushNotification` swallow failures. | Pass the bill's order id. Add a `dataType` option (section 11). |
| Admin settings | `GET/PATCH /admin/settings` in `routes/admin.js` (~line 1264 to 1414). `lib/delivery/deliverySetting.js` is the pattern for an `AppSetting` kill switch with a phone allowlist. | Copy that pattern (section 6). Import `parseAllowlist` and `normalizeAllowlistPhone` only. Do **not** reuse `allowlistAllows`: its signature is `(allowlist, buyerPhone, sellerPhone)` and it also checks the buyer. Plans check the seller phone alone, so write that one-line check in `subscriptionSetting.js`. |
| Seller profile | `PATCH /auth/me/profile` in `routes/auth.js` (~line 413) already updates `paymentPreference`. | Add `planPayTiming` there (section 5.3). |
| Listing feeds | `catalogListWhere` in `lib/listingCatalog.js` forces `REGULAR` for non-owners. `nearbyDiscovery.js`, `storefront.js`, `guestDiscovery.js`, `listingCatalogOrder.js` all hard-code `catalogType: "REGULAR"`. | A `PLAN` carrier does not leak into public feeds, as long as it is not `REGULAR`. Only the owner `ALL` branch of `catalogListWhere` leaks (section 9.5). |
| Listing status | Bulk pause, resume, publish and expiry skip rows with `status = "inactive"` (see `listing-bulk-expiry.test.js`). | Carrier rows are `inactive` forever. Plan lifecycle lives on `MealPlan.status`. |
| IST helpers | `lib/recurringAvailability.js` has `istClock`, `isoWeekdayFromYmd`, `startOfIstDay` (some not exported). | Write a small new `lib/subscriptions/istTime.js`. Do not edit `recurringAvailability.js`. |
| Migrations | `societybites-backend/prisma/migrations/<timestamp>_name/migration.sql`. Latest is `20261126120000_partner_search_retry`. Table names are quoted PascalCase. | New migration `20261127120000_meal_plans`. Additive only. |
| Tests | `scripts/run-tests.js` has `UNIT` (no DB) and `REGRESSION` (DB) lists. Tests are plain Node scripts in `tests/`. | Add new files to those lists (section 15). |
| Buyer place switch | `selectBuyerAddress` in `lib/buyerAddresses.js` copies the chosen place onto `User.societyId` and `User.flatId`. `POST /societies/join` refuses anyone who already has a society, and `PATCH /auth/me/profile` never writes society or flat. | The only buyer move path is `selectBuyerAddress`. Guard it (D20, 9.7). |
| Seller kitchen move | `submitKitchenMove` records a request. `approveKitchenMove` (admin) moves `User`, every non-campaign `Listing`, and open pre-order campaigns in one transaction. | Guard both. Also move `MealPlan.societyId` in that transaction, because the carrier `Listing` moves with it (9.7). |
| Account deletion | `deleteAuthenticatedAccount` runs in one transaction, anonymises the user and sets non-campaign listings `inactive`. | Guard inside the transaction and close the seller's plans (9.7). |
| Payment screen | `lib/screens/payment_screen.dart` titles itself `Payment`, offers `I've paid / will pay at pickup` when UPI is missing, and tells the buyer `Taking you back to Orders.` after mark-paid. `Order.type` already reaches Flutter as `final String type`. | Pack copy switch (D21, 12.9). |
| Scheduler | None for domain work. Only a rate-limit cleanup `setInterval` in `middleware/rateLimit.js`. | Add `lib/subscriptions/subscriptionReconcileJob.js` and start it from `index.js` the same way (in-process interval). Reuse `reconcileSubscription` (D14, section 7.15). |
| Seller insights | `lib/sellerInsights.js`, `GET /orders/seller/insights`. Qualifies on `status === "completed"`. No `type` filter today, so pack bills would otherwise inflate dish sales. | Split dish vs pack (D19, section 10.6). |

---

## 5. Data model

All money is `Float` (matches `Listing.price` and `Order.total`). Dates of meals are IST calendar strings `"YYYY-MM-DD"` (type `String`, `@db.VarChar(10)`). Strings sort correctly and avoid time-zone bugs. Instants are `DateTime`.

### 5.1 Prisma models to add to `prisma/schema.prisma`

```prisma
/// Terms of a meal plan. One row per plan. The plan's name, description, image, foodType
/// and pickup text live on the carrier Listing (catalogType PLAN, status inactive).
model MealPlan {
  id               String   @id @default(uuid())
  listingId        String   @unique
  sellerId         String
  societyId        String
  /// draft | open | paused | closed. Only `open` accepts new subscribers.
  status           String   @default("draft")
  pricePerMeal     Float
  /// ISO weekdays 1..7 the seller cooks this plan.
  cookDays         Int[]
  /// Minutes from IST midnight when the meal is delivered or ready for pickup.
  deliveryMinute   Int
  /// 6 | 12 | 24 | 48. Skip cutoff = deliveryMinute minus this many hours.
  noticeHours      Int
  /// Subset of 3, 7, 10.
  durationsDays    Int[]
  /// Subset of EVERY_DAY, EVERY_2ND_DAY, EVERY_3RD_DAY.
  cadences         String[]
  /// pickup | seller_delivery
  fulfilmentMethod String
  /// Null = no cap. Counts subscriptions in pending_payment or active.
  maxSubscribers   Int?
  /// Dish name per ISO weekday "1".."7". Only keys for cookDays are stored.
  /// Example: { "1": "Rajma", "2": "Khichdi" }. The common plate stays on the carrier description.
  dayMenu         Json     @default("{}")
  createdAt        DateTime @default(now())
  updatedAt        DateTime @updatedAt
  listing          Listing  @relation(fields: [listingId], references: [id])
  seller           User     @relation("SellerMealPlans", fields: [sellerId], references: [id])
  subscriptions    Subscription[]

  @@index([sellerId, status])
  @@index([societyId, status])
}

/// One buyer's pack. Terms are snapshotted so later plan edits never change a running pack.
model Subscription {
  id               String   @id @default(uuid())
  planId           String
  buyerId          String
  sellerId         String
  societyId        String
  /// pending_payment | active | ended | cancelled
  status           String
  cadence          String
  durationDays     Int
  /// IST date of the first meal as scheduled at creation (may shift once on activation).
  startDate        String   @db.VarChar(10)
  mealsTotal       Int
  pricePerMeal     Float
  totalAmount      Float
  /// ADVANCE | PAY_AFTER
  payTiming        String
  /// Snapshots of the plan terms at subscribe time.
  cookDays         Int[]
  deliveryMinute   Int
  noticeHours      Int
  fulfilmentMethod String
  /// Bill order. Always set. Created in the same transaction as the subscription.
  billOrderId      String   @unique
  /// Who cancelled: buyer | seller. Null unless cancelled.
  cancelledBy      String?
  cancelledAt      DateTime?
  endedAt          DateTime?
  /// Last time the reconcile job (or a route) finished reconcileSubscription on this row.
  /// Used to rotate the cron batch; null means never reconciled by the job.
  reconciledAt     DateTime?
  createdAt        DateTime @default(now())
  updatedAt        DateTime @updatedAt
  plan             MealPlan @relation(fields: [planId], references: [id])
  buyer            User     @relation("BuyerSubscriptions", fields: [buyerId], references: [id])
  billOrder        Order    @relation(fields: [billOrderId], references: [id])
  drops            SubscriptionDrop[]

  @@index([buyerId, status])
  @@index([sellerId, status])
  @@index([planId, status])
  @@index([status, reconciledAt])
}

/// One meal on one IST date.
model SubscriptionDrop {
  id                  String    @id @default(uuid())
  subscriptionId      String
  /// IST calendar date, YYYY-MM-DD.
  dropDate            String    @db.VarChar(10)
  /// scheduled | delivered | skipped | skipped_late | missed | cancelled
  status              String    @default("scheduled")
  /// buyer | seller | seller_holiday | system. Who caused the last status change.
  changedBy           String?
  /// Dish name copied from the plan's day menu for this drop's weekday, at the moment the drop was created.
  menuLabel           String?
  /// Set on a replacement drop: the drop whose skip or miss created it.
  replacementForDropId String?
  skippedAt           DateTime?
  deliveredAt         DateTime?
  createdAt           DateTime  @default(now())
  updatedAt           DateTime  @updatedAt
  subscription        Subscription @relation(fields: [subscriptionId], references: [id], onDelete: Cascade)

  @@unique([subscriptionId, dropDate])
  @@index([dropDate, status])
}
```

Add the back-relations Prisma requires:

- `Listing`: `mealPlan MealPlan?`
- `User`: `mealPlans MealPlan[] @relation("SellerMealPlans")`, `subscriptions Subscription[] @relation("BuyerSubscriptions")`
- `Order`: `subscription Subscription?`

Prisma back-relation names must be unique; adjust names if `prisma validate` complains.

### 5.2 Existing fields that gain new values (no column change)

- `Listing.catalogType`: add `PLAN` to the doc comment (`REGULAR | PREORDER | PLAN`).
- `Order.type`: add `subscription_pack` to the doc comment (`regular | pre_order | subscription_pack`).

### 5.3 One new column on `User`

```prisma
  /// ADVANCE_ONLY | ALLOW_PAY_AFTER. Seller-wide. Applies to meal plan packs only.
  planPayTiming String @default("ADVANCE_ONLY")
```

Wire it through the existing seller profile update (`PATCH /auth/me/profile`) the same way `paymentPreference` is wired. Validate it is one of the two values. Include it in the user JSON the app already receives so the seller settings screen can show it. Only sellers may change it.

### 5.4 Migration `prisma/migrations/20261127120000_meal_plans/migration.sql`

Additive only. Follow the style of `20261125140000_partner_delivery_task`. Write plain SQL for:

- `ALTER TABLE "User" ADD COLUMN "planPayTiming" TEXT NOT NULL DEFAULT 'ADVANCE_ONLY';`
- `CREATE TABLE "MealPlan"`, `"Subscription"`, `"SubscriptionDrop"` with the columns above. Integer arrays are `INTEGER[]`, string arrays `TEXT[]`.
- Unique indexes: `MealPlan_listingId_key`, `Subscription_billOrderId_key`, `SubscriptionDrop_subscriptionId_dropDate_key`.
- The listed non-unique indexes.
- Foreign keys: `MealPlan.listingId → Listing(id)`, `MealPlan.sellerId → User(id)`, `Subscription.planId → MealPlan(id)`, `Subscription.buyerId → User(id)`, `Subscription.billOrderId → Order(id)`, `SubscriptionDrop.subscriptionId → Subscription(id) ON DELETE CASCADE`.
- **One partial unique index that Prisma cannot express**, so it lives only in this SQL file:

```sql
CREATE UNIQUE INDEX "Subscription_one_open_per_buyer_plan"
  ON "Subscription" ("buyerId", "planId")
  WHERE "status" IN ('pending_payment', 'active');
```

  A buyer may hold one open subscription per plan. Catch Prisma error `P2002` on create and return 409 `ALREADY_SUBSCRIBED`.

Do **not** run `prisma migrate` against the owner's live database from an assistant session. Write the file, run `npx prisma validate` and `npx prisma generate`, and tell the owner to apply it. `npm start` runs migrate deploy; use `npm run dev` or `SKIP_DB_MIGRATE=true` until the owner accepts the migration (same warning as the partner-delivery migration).

---

## 6. Admin kill switch

New file `societybites-backend/lib/subscriptions/subscriptionSetting.js`. Copy the structure of `lib/delivery/deliverySetting.js`. Import `parseAllowlist`, `normalizeAllowlistPhone` from that file. Do not duplicate them.

- `AppSetting` key `subscriptions_mode`: `off` | `allowlist` | `on`. Missing or invalid value means `off`.
- `AppSetting` key `subscriptions_allowlist`: JSON array of phones stored as `+91XXXXXXXXXX`. Only the **seller** phone is checked.
- `getSubscriptionsMode()`, `getSubscriptionsAllowlist()`, `setSubscriptionsMode(value)`, `setSubscriptionsAllowlist(value)`, `getSubscriptionsAdminPayload()`. Read functions return the safe default on any DB error.
- `async function sellerMayOfferPlans(sellerPhone)` returns true when mode is `on`, or mode is `allowlist` and the seller phone is in the list.
- `async function assertCanCreateSubscriptions(seller)` throws a 403 error with `code: "SUBSCRIPTIONS_OFF"` when the plan's seller is not allowed. The plan's seller is the one checked, not the buyer.

Where the switch applies:

| Action | Blocked when seller not allowed |
|---|---|
| `POST /meal-plans`, `PATCH /meal-plans/:id/status` to `open` | yes |
| `POST /meal-plans/:id/subscribe` | yes |
| `GET /meal-plans` (buyer browse) | returns plans only from allowed sellers, otherwise an empty list |
| Reads, skip, pause, undo, delivered, missed, holiday, cancel, statement, payments | **never blocked** |

Admin API: extend `GET /admin/settings` to return `subscriptionsMode`, `subscriptionsAllowlist`, `subscriptionsAllowlistCount`. Extend `PATCH /admin/settings` to accept `subscriptionsMode` and `subscriptionsAllowlist` and write an audit log row the way the delivery fields do. Validation errors are 400.

Admin Flutter: add a "Meal plans" card to `lib/screens/admin/admin_dashboard_screen.dart` next to the Partner delivery card. A three-option selector (Off, Allowlist, On) and a phone list editor, built exactly like the Prorouting card. Copy must say plainly that Off stops new plans and new packs but running packs continue.

---

## 7. Core rules and algorithms

All of this lives in `societybites-backend/lib/subscriptions/`. Routes stay thin and call these modules. Keep each file under about 300 lines.

Suggested files:

- `istTime.js` time helpers
- `schedule.js` pure date and pack math (no DB, unit-tested)
- `ledger.js` pure statement builder (no DB, unit-tested)
- `subscriptionSetting.js` kill switch
- `subscriptionService.js` DB operations (create, skip, pause, undo, cancel, deliver, miss, holiday, reconcile, activate)
- `billOrder.js` builds and adjusts the bill `Order`
- `subscriptionSerializer.js` JSON for the app
- `subscriptionReconcileJob.js` in-process cron (section 7.15)
- `index.js` optional barrel

### 7.1 IST time helpers (`istTime.js`)

All pure functions, no external date library.

- `ymdFromDate(date)` → IST `YYYY-MM-DD` for an instant.
- `todayYmd(now)`.
- `addDays(ymd, n)` → `YYYY-MM-DD`. Do the arithmetic with `Date.UTC(y, m-1, d)` so there is no local-zone drift.
- `isoWeekday(ymd)` → 1..7.
- `istInstant(ymd, minuteOfDay)` → the `Date` for that IST wall time. Use `new Date(Date.UTC(y, m-1, d, 0, minuteOfDay) - 330 * 60000)`.
- `daysBetween(a, b)`.
- `isValidYmd(str)` strict `^\d{4}-\d{2}-\d{2}$` and a real calendar date.

### 7.2 Cadence

`EVERY_DAY` step 1. `EVERY_2ND_DAY` step 2. `EVERY_3RD_DAY` step 3. Step counts **cook days**, not calendar days.

### 7.3 Generate the first drops (`generateDropDates`)

Input: `{ startDate, durationDays, cookDays, cadence }`. Output: ascending array of `YYYY-MM-DD`.

1. Window is `startDate` through `addDays(startDate, durationDays - 1)` inclusive.
2. `eligible` = every date in the window whose ISO weekday is in `cookDays`, ascending.
3. Take `eligible[0]`, `eligible[step]`, `eligible[2*step]`, and so on.
4. If the result is empty, reject with 400 `NO_MEALS_IN_PACK` ("No cooking days fall in this pack. Pick another start date.").

`mealsTotal` = length of the result. `totalAmount` = `round2(mealsTotal * pricePerMeal)`. `round2` rounds to 2 decimals the way existing code does (`couponMoney` style).

**Worked example A.** Cook days Mon–Sat (1–6). Start Mon 2026-12-07, duration 14, `EVERY_2ND_DAY`.
Eligible: Dec 7, 8, 9, 10, 11, 12, 14, 15, 16, 17, 18, 19 (Sundays Dec 13 and Dec 20 are not cook days). Step 2 takes index 0, 2, 4, 6, 8, 10 → **Dec 7, 9, 11, 14, 16, 18**. Six meals.

### 7.4 Replacement drop (`nextDropDateAfter`)

Input: `{ lastDate, cookDays, cadence }`. Walk forward from `addDays(lastDate, 1)`. Count cook days. Return the date of the `step`-th cook day reached. For `EVERY_DAY` this is the next cook day.

`lastDate` is the latest `dropDate` of any drop in the subscription, **regardless of its status**. A replacement can never land on or before an existing drop.

### 7.5 Cutoff

`cutoffAt(sub, dropDate) = istInstant(dropDate, sub.deliveryMinute) - sub.noticeHours * 3600 * 1000`.

Uses the snapshot on the subscription, not the live plan.

`classifyChange(sub, drop, now)` returns one of:

- `FREE`: `now < cutoffAt`
- `LATE`: `cutoffAt <= now < istInstant(dropDate, deliveryMinute)`
- `LOCKED`: `now >= istInstant(dropDate, deliveryMinute)`, or the drop is not `scheduled`

### 7.6 Skip one meal (buyer)

`POST /subscriptions/:id/skip` body `{ dropDate, confirmLate }`.

Preconditions: caller is the buyer (from the JWT). Subscription status is `active`. Drop exists, status `scheduled`.

- `FREE`: set drop `skipped`, `changedBy = "buyer"`, `skippedAt = now`. Append one replacement drop (7.4) with `replacementForDropId` set. Both in one transaction.
- `LATE` and `confirmLate !== true`: respond 409 `{ code: "LATE_SKIP_NEEDS_CONFIRM", dropDate, cutoffAt }`. Change nothing.
- `LATE` and `confirmLate === true`: set drop `skipped_late`, `changedBy = "buyer"`. **No replacement.** The meal is charged.
- `LOCKED`: 400 `MEAL_LOCKED`.

Notify the seller (section 11). The push says whether it was a late skip.

### 7.7 Pause a range (buyer)

`POST /subscriptions/:id/pause` body `{ fromDate, toDate, confirmLate }`.

There is **no stored paused state.** A pause is a bulk skip of every `scheduled` drop with `fromDate <= dropDate <= toDate`.

1. Reject if `fromDate > toDate` or the range is more than 60 days (400).
2. Load the matching drops. If none, 400 `NOTHING_TO_PAUSE`.
3. Classify each. If any are `LATE` and `confirmLate !== true`, respond 409 `{ code: "LATE_SKIP_NEEDS_CONFIRM", lateDates: [...], freeDates: [...] }` and change nothing.
4. In one transaction, process drops in ascending order. `FREE` → `skipped` + a replacement each. `LATE` → `skipped_late`, no replacement. `LOCKED` drops are left alone and reported.
5. Replacements are appended one after another, each after the previous latest drop, so they stay in order.
6. Respond with the updated drop list and a summary `{ skipped, skippedLate, locked }`.
7. One push to the seller for the whole pause, not one per day.

"Resume early" is the **undo** below. The UI shows a "paused" label on any run of skipped days that includes today or the future. This is computed in Flutter, not stored.

### 7.8 Undo a skip (buyer)

`POST /subscriptions/:id/unskip` body `{ dropDate }`.

Allowed only when the drop is `skipped` (free skip), the cutoff has not passed (`FREE`), and its replacement drop (`replacementForDropId = this drop's id`) is still `scheduled`. Then set the drop back to `scheduled` and delete the replacement. Otherwise 400 `CANNOT_UNDO`. A `skipped_late` meal cannot be undone.

### 7.9 Seller marks delivered or missed

`POST /subscriptions/:id/drops/:dropId/delivered`: seller only (the JWT user is `sub.sellerId`, or an owner-staff viewer is **not** allowed to write). Requires `dropDate <= today IST` and status `scheduled`. Sets `delivered`, `deliveredAt`, `changedBy = "seller"`.

`POST /subscriptions/:id/drops/:dropId/missed`: seller only. Allowed on a `scheduled` or `delivered` drop whose `dropDate <= today IST`. Sets `missed`, appends a replacement (7.4). If the drop was `delivered`, clear `deliveredAt`. A seller may correct a mistake: `missed → delivered` is allowed while the subscription is not `ended`; delete the replacement if it is still `scheduled`.

`POST /seller/subscriptions/deliver-today` body `{ planId? }`: sets every `scheduled` drop dated today (IST) for this seller (optionally one plan) to `delivered`. Returns the count.

Notify the buyer on `missed` only (section 11).

### 7.10 Seller holiday

`POST /meal-plans/:id/holiday` body `{ fromDate, toDate }`: for every subscription of that plan in `active` status, skip every `scheduled` drop in the range with `changedBy = "seller_holiday"` and append a replacement per skipped drop, **without a cutoff check** (the seller's closure is not the buyer's fault). Range limit 30 days, `fromDate >= today`. One push per affected buyer. Respond with `{ subscriptions, drops }` counts.

### 7.11 Settle and end (lazy reconcile)

`reconcileSubscription(sub, now)` runs at the start of every read and write route for a subscription, and for each subscription returned by list endpoints. It must be **idempotent** and safe to run concurrently (use conditional `updateMany` with a status guard, never blind updates).

1. **Pending payment, bill paid.** If `status = "pending_payment"` and the bill's `paymentStatus = "seller_confirmed"`, run `activateSubscription` (7.12). This repairs a missed hook.
2. **Pending payment, stale.** If `status = "pending_payment"` and `createdAt` is older than 48 hours and the bill `paymentStatus = "pending"`, cancel the subscription and the bill (status `cancelled`, `cancelledAt`, `cancelReason = "Pack not paid in time"`), delete nothing else.
3. **Auto-deliver.** For each `scheduled` drop with `now >= startOfIstDay(addDays(dropDate, 2))` (end of the drop day plus 24 hours of grace), set `delivered`, `changedBy = "system"`. This applies to `active` and `cancelled` subscriptions. The seller can still flip it to `missed` until the subscription is `ended`.
4. **End.** If `status = "active"` and no drop is `scheduled`, set `status = "ended"` and `endedAt = now`. If the bill is a pay-after bill and still unpaid, notify the buyer once (section 11, `subscription_ended`). Use the `ended` transition itself as the "once" guard: only the request whose conditional update changed the row sends the push.
5. A `cancelled` subscription stays `cancelled`. Its remaining past-cutoff `scheduled` drops still settle through step 3 and the seller board.

Lazy reconcile on every read/write **stays**. The cron (7.15) is what makes untouched packs settle on time without waiting for a human to open the screen.

### 7.12 Activation

`activateSubscription(subId)` is called by the payment-confirm hook (section 9.2) and by reconcile step 1.

1. Run only if `status = "pending_payment"`. Use a conditional update so it runs once.
2. Compute the first drop's cutoff. If `now >= cutoffAt(firstDrop)` the start date is no longer valid. Then move `startDate` to the **earliest date `d >= todayYmd` for which `generateDropDates` yields a first drop whose cutoff is still in the future**. Delete all existing drops and regenerate them from that start with the same duration and cadence. `mealsTotal` may change if the window now covers different cook days; if it does, **keep `mealsTotal` and `totalAmount` as paid** and generate drops until the count equals the paid `mealsTotal` (use 7.4 to extend). The buyer always gets the meals they paid for.
3. Set `status = "active"`.
4. Notify the buyer `subscription_activated` with the first meal date.

### 7.13 Cancel

`POST /subscriptions/:id/cancel` (buyer) and `POST /seller/subscriptions/:id/cancel` (seller), body `{ reason? }`.

1. Allowed when status is `pending_payment` or `active`.
2. **Pending payment:** cancel the bill (`status = "cancelled"`, `cancelledAt`), set the subscription `cancelled`. Delete or set all drops `cancelled`.
3. **Active, buyer cancels:** every `scheduled` drop with `FREE` classification becomes `cancelled`. `LATE` and `LOCKED` drops stay `scheduled` and will be delivered and charged (consistent with D7).
4. **Active, seller cancels:** every `scheduled` drop becomes `cancelled`, ignoring cutoff.
5. Set subscription `cancelled`, `cancelledBy`, `cancelledAt`.
6. **Bill adjustment** (`billOrder.js`, `adjustBillAfterCancel`), only when the bill's `paymentStatus = "pending"` (unpaid, includes pay-after):
   - Charged meals = drops in `delivered`, `skipped_late`, or still `scheduled` (past-cutoff, buyer cancel). For seller cancel charged meals = `delivered` + `skipped_late` only.
   - If charged meals is 0, set the bill `cancelled`.
   - Otherwise update the bill item `quantity`, `subtotal`, and `total` to `charged × pricePerMeal`.
7. If the bill was already paid (`buyer_marked_paid` or `seller_confirmed`), **do not touch it**. The statement shows `refundDue` (section 8.2). Buyer and seller settle in chat. Push the other party and say so.
8. Notify the other party `subscription_cancelled`.

Cancelling a subscription never deletes data. It is history.

### 7.14 Subscribe (create)

`POST /meal-plans/:id/subscribe` body `{ cadence, durationDays, startDate, payTiming }`.

1. Gate: `assertCanCreateSubscriptions` for the plan's seller (D16). Buyer has a society and `societyId === plan.societyId` (D15). Buyer is not the seller.
2. Plan `status = "open"`. Seller still passes the FSSAI gate: reuse `assertSellerCanReceiveOrders(sellerId)` from `lib/fssaiCompliance` exactly as `POST /orders` does. Do **not** call `assertSellerKitchenOpen` (kitchen hours are for same-day ordering).
3. `cadence` is in the plan's `cadences`. `durationDays` is in `durationsDays`. `startDate` is a valid IST date, `>= todayYmd`, and not more than 30 days ahead.
4. `payTiming` is `ADVANCE` or `PAY_AFTER`. `PAY_AFTER` requires all of: seller `planPayTiming = "ALLOW_PAY_AFTER"`; the buyer has at least one earlier subscription with this seller with `status = "ended"` whose bill has `paymentStatus = "seller_confirmed"`; the buyer has no subscription with this seller whose bill is not cancelled and has `paymentStatus != "seller_confirmed"`. Otherwise 400 `PAY_AFTER_NOT_ALLOWED`. When allowed, the app may offer the choice; the server is the judge.
5. Capacity: if `maxSubscribers` is set, count subscriptions of the plan in `pending_payment` or `active`. At or above the cap → 409 `PLAN_FULL`.
6. Generate drop dates (7.3). The first drop's cutoff must be in the future, else 400 `START_TOO_SOON` with the earliest valid start date in the message.
7. In **one transaction** create: the bill `Order` (section 9.1), the `Subscription` (status `pending_payment` for `ADVANCE`, `active` for `PAY_AFTER`), and all `SubscriptionDrop` rows. Catch `P2002` on the partial unique index → 409 `ALREADY_SUBSCRIBED`.
8. Notify the seller `subscription_started`. Respond 201 with the subscription JSON including `billOrderId` so the app can open `PaymentScreen`.

`POST /meal-plans/:id/quote` takes the same body without `payTiming` and returns `{ mealsTotal, totalAmount, mealValue, dropDates, menu, firstCutoffAt, endDate, canPayAfter }`. `menu` is the list from section 7.17. Same validation, no writes. The app calls it to show the live preview.

### 7.17 Week menu (D23, required in v1)

The plan description is the plate that stays the same ("Rice, one curry, three chapatis"). The curry, or whatever changes, is a dish name on each cook day. The seller is advertising a week, not a different plan for each buyer.

**Stored on the plan.** `MealPlan.dayMenu` is a JSON object. Keys are ISO weekdays `"1"` (Monday) through `"7"` (Sunday). The value is the dish name, 2 to 40 characters, trimmed. Keys that are not in `cookDays` are dropped. Every selected cook day must have a name before the plan can be published or moved to `open`. A draft may omit names. Editing the menu changes only packs created after the edit.

**What the buyer sees.**

- The plan detail shows the whole week the seller cooks, in weekday order: `Monday · Rajma`, `Tuesday · Khichdi`.
- The quote, and the pack after subscribe, list only the meals in that pack, in date order. A 3-day pack starting Wednesday shows Wednesday's dish, Thursday's dish, and Friday's dish. It does not restart the week at Monday. The first day of the pack is the first cook day on or after the start date.
- A 10-day pack repeats the week. The second Monday shows Monday's dish again.

**Copied onto each meal.** When a drop is created, set `SubscriptionDrop.menuLabel` from `dayMenu` for that date's weekday. A replacement meal (skip, miss, or holiday) takes the label of its own new date, using the plan menu at the moment the replacement is created. Later edits to the plan do not rewrite labels already stored on a pack.

**Swap is version 2. Do not build it.** A buyer must not move Sunday's dish onto Friday in v1. The framework is ready because the dish name lives on the drop (`menuLabel`), not only on the plan. A future swap exchanges `menuLabel` on two `scheduled` drops of the same pack whose cutoffs are still in the future. The dates, the kitchen's cook day, the price, and the other buyers' meals stay put. Do not add a swap route, a swap flag, or a second menu column in v1. Do not store the dish only on the plan, or that swap would have nowhere to write.

**Shown in three places.** The quote `menu` array is `{ date, weekday, label }`. The buyer's day grid shows `label` under the day number. The seller's today board shows `label` on the row so the cook sees "Rajma" and not only the plan name.

**Migration.** Do not edit `20261127120000_meal_plans`; it is already applied on UAT. Add a new migration `prisma/migrations/20261129120000_meal_plan_day_menu/migration.sql`:

- `ALTER TABLE "MealPlan" ADD COLUMN "dayMenu" JSONB NOT NULL DEFAULT '{}';`
- `ALTER TABLE "SubscriptionDrop" ADD COLUMN "menuLabel" TEXT;`

Apply it to UAT with `prisma migrate deploy`. No backfill is required. Plans created before this column publish only after the seller fills the day names.

**Code.** Validate in `mealPlanInput.js`. Build the `menu` list in the quote from `generateDropDates` plus `dayMenu`. Set `menuLabel` wherever a drop row is inserted (subscribe, replacement, holiday). Include `dayMenu` on plan JSON and `menuLabel` on drop JSON.

### 7.15 In-process reconcile cron (`subscriptionReconcileJob.js`)

**How it is implemented (v1):**

1. New file `societybites-backend/lib/subscriptions/subscriptionReconcileJob.js`.
2. `startSubscriptionReconcileJob({ prisma, intervalMs, batchSize, logger })` is called once from `societybites-backend/index.js` after the server listens (same lifecycle idea as the rate-limit `setInterval`).
3. Default `intervalMs` = `15 * 60 * 1000` (15 minutes). Override with env `SUBSCRIPTION_RECONCILE_INTERVAL_MS` (integer, minimum 60_000). Default `batchSize` = 100. Override with `SUBSCRIPTION_RECONCILE_BATCH_SIZE` (1 to 500).
4. Each tick:
   - Find up to `batchSize` subscriptions where `status` is in `pending_payment`, `active`, or `cancelled` (cancelled still needs auto-deliver of leftover past drops), ordered by `updatedAt` ascending so stale rows are preferred.
   - For each id, load the subscription with drops + bill, call `reconcileSubscription(sub, new Date())` inside try/catch. Log and continue on failure. Never throw out of the tick.
   - If the batch is full, the next tick continues (fairness via `updatedAt` — reconcile should bump `updatedAt` when it changes a row; if a no-op, touch `updatedAt` only when the job wants to rotate, **or** use `id` cursor — Grok picks the simpler of: bump a `reconciledAt` DateTime column on Subscription in the same migration, and order by `reconciledAt` nulls first then ascending. Prefer adding `reconciledAt DateTime?` on `Subscription` so no-op ticks still rotate the batch).
5. **Do not** gate the job on `subscriptions_mode`. Mode off only blocks new plans/subscribes; running packs must still auto-deliver, end, and cancel stale unpaid advance packs.
6. **Tests / local:** do not start the job when `NODE_ENV === "test"` or when `SUBSCRIPTION_RECONCILE_DISABLED=true`. Export `runSubscriptionReconcileOnce` for unit/regression tests that pass a fake `now` through to `reconcileSubscription`.
7. Optional: call `.unref()` on the timer so a quiet process can exit in one-off scripts; the long-running API process keeps the timer alive either way.
8. No `node-cron` package, no OS crontab, no DigitalOcean/Render cron job in v1. One API replica is enough; if two API processes run, idempotent reconcile + conditional updates make double ticks safe (at-most duplicate work, not double replacements).

**What the cron guarantees that lazy-only did not:**

| Event | Cron effect |
|---|---|
| Advance pack unpaid > 48h | Cancelled even if nobody opens the screen |
| Last meal + 24h grace passed | Auto-delivered and pack `ended` |
| Pay-after pack just ended unpaid | One `subscription_ended` push asking to pay |
| Seller never opens board for a day | Drops still settle for buyers who also stay away |

A "plan ending soon" reminder (e.g. 2 days before last scheduled drop) is **not** in v1. Only the reconcile outcomes above.

### 7.16 Pay-after (product behaviour, already D5 / D18)

This is not a second payment system. It is a **when** flag on the same pack bill.

| Actor | What they see / do |
|---|---|
| Seller | On Meal plans screen: "When can buyers pay?" → Always in advance **or** Allow repeat buyers to pay after the pack. Saved as `User.planPayTiming` via `PATCH /auth/me/profile`. |
| New buyer with that seller | Quote `canPayAfter: false`. UI shows only "Pay in advance by UPI". Subscribe creates `pending_payment` + unpaid bill; pack activates on seller confirm. |
| Repeat buyer (finished + paid earlier pack, no unpaid bill, seller allows) | Quote `canPayAfter: true`. Choice: Pay now (default) or Pay after my pack. Pay-after creates status `active` immediately with an unpaid bill (`paymentStatus: pending`). Meals run. Buyer pays anytime via the same `PaymentScreen` on `billOrderId`. |
| Pack ends, still unpaid | Reconcile (lazy or cron) sets `ended` and sends one push. Unpaid banner stays on My packs / detail until they pay. Seller can send the existing payment reminder on the bill. |

Server is the judge on every subscribe. No hard calendar due date in v1 (parked).

---

## 8. Ledger (pack statement)

Read-only. Derived from drops and the bill each time. **Do not store it.**

### 8.1 Rules (`ledger.js`, pure)

- `mealValue = round2(totalAmount / mealsTotal)`. The last counted meal (latest date) absorbs rounding: `totalAmount - mealValue * (mealsTotal - 1)`. With a flat per-meal price in v1 this is exact; the rule exists for future discounts.
- Walk drops in date order. A drop **consumes** value when its status is `delivered` or `skipped_late`. `scheduled` drops are shown as upcoming and do not reduce the balance yet. `skipped`, `missed`, `cancelled` consume nothing.
- Opening balance is the pack value `totalAmount`.
- Payment state is shown separately: `paid` (bill `seller_confirmed`), `marked` (`buyer_marked_paid`), or `due` (anything else).
- `refundDue` is `max(0, paidAmount - consumedValue - scheduledCountedValue)` only when the subscription is `cancelled` and the bill was paid before cancel. `paidAmount` is the bill `total`. `scheduledCountedValue` is the value of past-cutoff `scheduled` drops that will still be delivered. Round to 2 decimals.

### 8.2 Response shape

```json
{
  "subscriptionId": "…",
  "totalAmount": 600,
  "mealsTotal": 6,
  "mealValue": 100,
  "payment": { "state": "paid", "amount": 600, "billOrderId": "…" },
  "delivered": 5,
  "skippedFree": 1,
  "skippedLate": 1,
  "missed": 1,
  "upcoming": 0,
  "consumedValue": 600,
  "balance": 0,
  "refundDue": 0,
  "entries": [
    { "date": "2026-12-07", "kind": "delivered", "amount": -100, "balanceAfter": 500, "note": null },
    { "date": "2026-12-09", "kind": "skipped", "amount": 0, "balanceAfter": 500, "note": "Meal added on 2026-12-14" }
  ]
}
```

`kind` is one of `delivered`, `skipped`, `skipped_late`, `missed`, `cancelled`, `scheduled`. `note` is short plain text. Do not localise on the server.

**Worked example B** (cook days Mon–Sat, ₹100 per meal, delivery 13:00, notice 24 h, `EVERY_DAY`, 7 days from Mon 2026-12-07, so six meals, total ₹600):

| Step | Result |
|---|---|
| Drops created | Dec 7, 8, 9, 10, 11, 12 |
| Buyer skips Dec 9 on Dec 7 at 20:00 (cutoff is Dec 8 13:00) | Free. Dec 9 `skipped`. Replacement after the last drop (Dec 12): Dec 13 is Sunday, so **Dec 14** |
| Buyer skips Dec 10 on Dec 9 at 15:00 (cutoff Dec 9 13:00 has passed) | Needs confirm. Dec 10 `skipped_late`, still charged, no replacement |
| Seller marks Dec 7, 8 delivered | `delivered` |
| Seller marks Dec 11 `missed` | Replacement after last drop (Dec 14): **Dec 15** |
| Seller marks Dec 12, 14, 15 delivered | `delivered` |
| Final drops | 7 D, 8 D, 9 S, 10 SL, 11 M, 12 D, 14 D, 15 D |
| Counted meals | 5 delivered + 1 late skip = 6 (matches bought) |
| Balance | 600 → 500 → 400 → (Dec 9: 400) → 300 (Dec 10, charged) → (Dec 11: 300) → 200 → 100 → 0 |

Use this exact example as a unit test.

---

## 9. The bill `Order` and the exact edits to existing code

### 9.1 Bill contract (`lib/subscriptions/billOrder.js`)

Build with `prisma.order.create` inside the subscribe transaction. Do not call `POST /orders`.

| Field | Value |
|---|---|
| `orderNumber` | `generateOrderNumber()` |
| `buyerId` | JWT user |
| `societyId` | plan's society |
| `type` | `"subscription_pack"` |
| `status` | `"accepted"`, `acceptedAt = now` |
| `paymentMethod` | `"upi"` |
| `paymentStatus` | `"pending"` |
| `paymentProvider` | `DIRECT_UPI` from `lib/payments/providers` |
| `fulfilmentMethod` | plan's `fulfilmentMethod` |
| `fulfilmentNotes` | e.g. `Meal plan: 6 meals, every day` |
| `deliveryCharge` | `0` |
| `communityFee` | `0` (no platform fee on packs in v1) |
| `subtotal` and `total` | `totalAmount` |
| `items` | one row: `listingId` = carrier listing id, `quantity = mealsTotal`, `unitPrice = pricePerMeal` |

Seller UPI ID: the existing payment screen reads it from the listing's seller. The seller must have `upiId` (the same precondition as creating a listing). Check it when the plan is created and again at subscribe.

`autoAccepted`, coupons, stock reservation, idempotency records, partner delivery lock (`lockPartnerDeliveryIfEligible`), WhatsApp, and `notifyOrderCreated` are **not** called for the bill.

### 9.2 Payment confirm hook (`routes/payments.js`)

After the `seller_confirmed` update in `POST /:orderId/confirm` (~line 185 to 199), and before or after the existing push, add:

```js
if (updated.type === "subscription_pack") {
  try { await onSubscriptionBillPaid(updated); } catch (err) { logger.error(...); }
}
```

`onSubscriptionBillPaid(order)` in `subscriptionService.js`:

1. **Complete the bill in the same write as the confirm, not afterwards.** The confirm route sends its response from the `updated` row it just wrote (`serializeOrderStatusPatch(updated)`). If the hook completed the bill after that, the seller's app would be told `accepted` while the database says `completed`. So in the existing `prisma.order.update` in `POST /:orderId/confirm`, add to `data`: `...(order.type === "subscription_pack" && order.status === "accepted" ? { status: "completed", completedAt: new Date() } : {})`. The hook then only activates the subscription and does not touch the bill. One extra spread in an existing call; no second update.
2. Find the subscription by `billOrderId`. If `status = "pending_payment"`, run `activateSubscription`.
3. Never throw. Never block the HTTP response. Reconcile step 1 repairs any failure.

Use the existing `logger` module. The response to the seller is unchanged.

### 9.3 Edits to `routes/orders.js`

1. **Guard against buying a plan through the normal cart.** In the per-item validation loop of `POST /orders` (near the `You cannot order your own listing` check, ~line 860), add:
   ```js
   if (listing.catalogType === "PLAN") {
     return res.status(400).json({
       error: "Meal plans are bought from the Meal plans screen.",
       code: "PLAN_NOT_ORDERABLE",
     });
   }
   ```
   Put it **before** the kitchen-open and FSSAI checks so the message is clear.
2. **Block manual lifecycle changes on a bill.** Add a small helper `assertNotSubscriptionPack(order)` that throws 400 `SUBSCRIPTION_BILL` with the message "Meal plan bills are managed from Meal plans." Call it at the top of these handlers after the order is loaded: `PATCH /:id/status`, the reject route (~line 1664), the ready-by set and clear routes (~line 1722 and ~1784), and the complete path. Buyer cancel is handled by `PATCH /:id/status` with `cancelled`, so that guard also stops a buyer cancelling a pack bill through the order screen. Cancel is only via `POST /subscriptions/:id/cancel`.
3. **Hide bills from the kitchen and buyer order lists.**
   - `lib/sellerOrderList.js`: add `type: { not: "subscription_pack" }` to `sellerOrdersBaseWhere`. This covers active, older, recent past, and pending counts.
   - `GET /orders` in `routes/orders.js`: add the same filter to the **buyer** query (~line 368) and to the unscoped seller query (~line 349).
   - Bills still appear in `GET /orders/:id`, the reconciliation endpoints (`/orders/seller/reconciliation/*`), seller insights, and admin order screens. That is intended: they are real money. **Verify** that the reconciliation query includes `accepted` UPI orders in the pending phase, so the seller can confirm a pack payment there as well as on the plan screen. Do not change reconciliation otherwise.
4. **Seller stats counters** (`routes/orders.js` ~line 422 to 428, `prisma.listing.count({ where: { sellerId } })` and siblings): add `catalogType: { not: "PLAN" }` so carrier rows do not inflate "total listings". Same for the counts in `lib/adminCityDashboard.js` (~line 223) and `lib/consoleAdmin.js` (~line 14) and the admin listing queries in `routes/admin.js` (~lines 918, 1193), and the admin users list that selects `listings: true` and returns `listingsCount: _count.listings` (~lines 780 to 793): exclude `PLAN` unless admin explicitly asks. These are cosmetic. Do them if the diff stays small; list any you skip in the handover.
5. **Seller stats revenue and order counts** (`GET /orders/seller/stats`, `routes/orders.js` ~lines 384 to 492). This was missing from the first version of this page. The route builds `todayOrders`, `allSellerOrders`, `statusCounts`, `todayRevenue`, `weekRevenue`, `monthRevenue`, `totalRevenue` and `totalOrders` from every order of the seller with **no type filter**. A pack bill is `completed` as soon as the seller confirms payment, so without a change a ₹600 pack lands in "today's revenue" and an `accepted` bill inflates `statusCounts.accepted`. That would contradict dish insights (10.5), which exclude packs. Add `type: { not: "subscription_pack" }` to the five order queries that feed those numbers (`todayOrders`, `allSellerOrders`, `allTimeCompletedOrders`, `monthCompletedOrders`). **Leave `pendingPaymentConfirmations` unfiltered**: a pack bill waiting for the seller's confirmation is a real payment to confirm, and the reconciliation list already shows it. Pack money is reported only in the `mealPlans` block (10.5).
6. **Reconciliation keeps packs, on purpose.** `lib/sellerPaymentReconciliation.js` excludes only `cancelled` and `rejected` and selects by `createdAt` range, so a pack bill shows as PENDING until the seller confirms and then PAID. The existing payment-reminder route also works on it (it needs only a non-terminal, uncollected order past the 24-hour cooldown). Do not filter packs out there. Two consequences to document, not fix: the reconciliation "sales" total includes pack money while `GET /orders/seller/stats` and dish insights do not, and a pack bill created on one date and paid weeks later is counted in the range of its creation date.

### 9.4 Edits to `routes/reviews.js`

In `POST /reviews` (~line 100), reject orders with `type = "subscription_pack"` (400 "Meal plan packs cannot be reviewed yet."). Hide the review prompt for that type in Flutter. Plan reviews are a later feature.

### 9.5 Edits to `lib/listingCatalog.js` and `routes/listings.js`

1. `catalogListWhere`: the owner `ALL` branch currently returns `base` (every catalog). Change it to `{ ...base, catalogType: { in: ["REGULAR", "PREORDER"] } }` so a seller's My Listings never shows carrier rows.
2. `isRegularMarketplaceListing`: change `catalogType !== "PREORDER"` to `(catalogType || "REGULAR") === "REGULAR"`.
3. **Guard the carrier from generic listing edits.** Add a small middleware in `routes/listings.js`, registered before the existing routes, that runs for non-`GET` requests to `/:id` and `/:id/*` when `:id` looks like a UUID. It loads `{ catalogType }` and returns 400 `PLAN_CARRIER` ("Edit meal plans from Meal plans.") when it is `PLAN`. Non-UUID ids (like `catalog-order`) pass through untouched. This covers `PUT`, `PATCH` (catalog-type, publish, pause, resume, price, discount) and `DELETE`.
4. `parseCatalogType` and `CATALOG_TYPES` are **not** changed (D12).

### 9.6 Other leaks to confirm, no change expected

These hard-code `catalogType: "REGULAR"` and need no edit: `lib/nearbyDiscovery.js`, `lib/storefront.js`, `lib/guestDiscovery.js`, `lib/listingCatalogOrder.js`. `routes/preorderCampaigns.js` already requires a `PREORDER` source. Grok must still run a `Grep` for `prisma.listing.findMany` and `.listing.count` and confirm no other buyer-facing query lists `PLAN` rows. Report any it finds.

### 9.7 Move and delete guards (D20, required in v1)

**Rule.** A person cannot change place or leave the app while a pack of theirs is open. An open pack is a `Subscription` with `status` in `pending_payment` or `active`. The guard is **always on** and ignores `subscriptions_mode`.

**New file** `societybites-backend/lib/subscriptions/subscriptionGuards.js`. It takes a Prisma client or transaction as its first argument so callers inside `$transaction` stay atomic.

- `OPEN_STATUSES = ["pending_payment", "active"]`.
- `countOpenAsBuyer(db, userId)`: `subscription.count({ where: { buyerId: userId, status: { in: OPEN_STATUSES } } })`.
- `countOpenAsSeller(db, sellerId)`: same with `sellerId`.
- `assertNoOpenAsBuyer(db, userId, action)` and `assertNoOpenAsSeller(db, sellerId, action)`. `action` is `"move"` or `"delete"`. They throw an error with `statusCode = 409` and `code = "OPEN_SUBSCRIPTIONS"`. The global handler already returns `{ error }`; also attach `code` the way other `err.code` throws do. Check how `routes/orders.js` returns `code` and match it.
- `assertNoUnpaidPackBillsAsBuyer(db, userId)`: only for **account deletion**. Throws 409 `UNPAID_PACK_BILL` when the buyer has a subscription in `ended` whose bill is not `cancelled` and has `paymentStatus != "seller_confirmed"` (a pay-after pack that ended unpaid). Message: "You still owe a meal plan payment. Pay it before deleting your account." This stops a pay-after buyer from deleting the account to skip the bill. It does not block moving.

**Messages (plain text, no jargon):**

| Who | Action | Message |
|---|---|---|
| Buyer | change place | "You have an active meal plan. End your meal plan, or wait for it to finish, before you change your place." |
| Buyer | delete account | "You have an active meal plan. End your meal plan, or wait for it to finish, before you delete your account." |
| Seller | submit kitchen move | "You have active meal plan subscribers. End their packs, or wait for them to finish, before you move your kitchen." |
| Seller | delete account | "You have active meal plan subscribers. End their packs, or wait for them to finish, before you delete your account." |
| Admin | approve kitchen move | "This seller has active meal plan subscribers. Ask them to end the packs first." |

**Pause does not unblock.** The owner's wording was "pause or end". A pause is only a bulk skip (7.7): the subscription stays `active` and replacement meals are appended, so the guard still fires. The messages therefore say **end** (cancel) or **wait**, not pause. Do not add a stored paused state for this. A buyer unblocks by cancelling the pack (7.13, which also works for the seller side) or by the pack reaching `ended`.

**Hook points (exactly these, no others):**

| Place | Change |
|---|---|
| `lib/buyerAddresses.js` `selectBuyerAddress` | After the place row is found and before the transaction: read the user's current `societyId` and `flatId` from the database. If `row.societyId !== current.societyId` **or** `row.flatId !== current.flatId`, call `assertNoOpenAsBuyer(prisma, user.id, "move")`. Selecting the already selected place is a no-op and stays allowed. A flat change in the same society is also blocked, so the seller's delivery list never goes stale and no address snapshot is needed. `addBuyerAddress` and `deleteBuyerAddress` need no change (deleting the selected place is already refused, and adding does not switch unless the buyer had none). |
| `lib/kitchenMove.js` `submitKitchenMove` | After `assertSeller(user)`: `assertNoOpenAsSeller(prisma, user.id, "move")`. |
| `lib/kitchenMove.js` `approveKitchenMove` | Inside the existing transaction, before `tx.user.update`: `assertNoOpenAsSeller(tx, row.userId, "approve")`. This covers a move that was requested before the first subscriber arrived. Use the admin message above. |
| `lib/kitchenMove.js` `approveKitchenMove`, same transaction | **Keep plans coherent.** The existing `tx.listing.updateMany` already moves the carrier listing (its `campaignId` is null). Add `tx.mealPlan.updateMany({ where: { sellerId: row.userId }, data: { societyId: row.toSocietyId } })` so `MealPlan.societyId` follows the carrier. Open packs cannot exist here (guard above), so no subscription needs rewriting. Past subscriptions keep their own `societyId` as history. |
| `lib/accountDeletion.js` `deleteAuthenticatedAccount` | Inside the transaction, after the `alreadyDeleted` early return and before any destructive update: `assertNoOpenAsBuyer(tx, userId, "delete")`, `assertNoOpenAsSeller(tx, userId, "delete")`, `assertNoUnpaidPackBillsAsBuyer(tx, userId)`. Check **both** sides regardless of `User.role`, because role is a single string and a user may hold history on either side. After the guards pass, also close the seller's plans in the same transaction: `tx.mealPlan.updateMany({ where: { sellerId: userId, status: { in: ["draft", "open", "paused"] } }, data: { status: "closed" } })`. Without this a deleted kitchen's plan could stay `open` in browse. |

**Flutter.** No new screen. The three entry points already show a server error: the place switcher, the kitchen move request, and the delete-account dialog. Read each and confirm it shows the server `error` text and not a generic "Something went wrong". If one swallows it, show the server message in its existing error style. Do not add a pre-check call.

**Stale reads.** A pack that has finished but not yet been reconciled still counts as open until the reconcile job (7.15, every 15 minutes) or any read ends it. That is acceptable. Do not call reconcile inside the guard.

**Tests.** Section 15.2 steps 17 to 20 and 15.1 `subscription-guards.test.js`.

### 9.8 Known gaps to record in `docs/KNOWN_ISSUES.md` (not fixed in v1)

- Admin **suspend** of a user with an open pack is not guarded. Running packs of a suspended seller stay open until someone cancels them.
- A seller who closes a plan cannot move the kitchen until each open pack has ended or been cancelled (by design, D20), because closing a plan does not touch running packs.
- No "plan ending soon" reminder push (only end / pay-after ended / stale cancel via reconcile).
- Multi-replica APIs may run the reconcile interval twice; safe because reconcile is idempotent, but not a leader-elected job.

---

## 10. API reference

All routes need `requireUser` and derive identity from the JWT. Never accept `buyerId`, `sellerId`, or `societyId` from the body. Errors use `{ error, code? }`. Handlers use `asyncHandler`. Mount new routers in `index.js`:

```js
app.use("/meal-plans", require("./routes/mealPlans"));
app.use("/subscriptions", require("./routes/subscriptions"));
app.use("/seller/subscriptions", require("./routes/sellerSubscriptions"));
```

(One file for seller routes under `/seller/subscriptions` is fine. Grok may merge into fewer files if cleaner, but keep handlers thin.)

### 10.1 Plans (seller)

| Method and path | Purpose |
|---|---|
| `GET /meal-plans/mine` | Seller's plans. Returns `{ canCreate, canCreateReason, planPayTiming, plans: [...] }`. `canCreate` comes from the kill switch and seller role. Each plan includes live counts `{ activeSubscribers, pendingSubscribers }`. |
| `POST /meal-plans` | Create a plan (status `draft`, or `open` if `publish: true`). |
| `PATCH /meal-plans/:id` | Edit. Seller of the plan only. Changes affect only **new** subscriptions. |
| `PATCH /meal-plans/:id/status` | Body `{ status }`: `open`, `paused`, `closed`, `draft`. Opening requires the kill switch to allow. `closed` is final (no reopen). Existing subscriptions are never touched. |
| `POST /meal-plans/:id/holiday` | Section 7.10. |

Create and edit body:

```json
{
  "name": "Lunch thali",
  "description": "Rice, dal, one sabzi, two rotis",
  "imageUrl": "https://… (same upload flow as listings)",
  "foodType": "VEG",
  "pickupLocation": "My Home (Verified)",
  "pricePerMeal": 100,
  "cookDays": [1, 2, 3, 4, 5, 6],
  "deliveryMinute": 780,
  "noticeHours": 24,
  "durationsDays": [3, 7, 10],
  "cadences": ["EVERY_DAY", "EVERY_2ND_DAY"],
  "fulfilmentMethod": "pickup",
  "maxSubscribers": 20,
  "publish": true
}
```

Validation (all 400 with a plain message):

- Seller role (`seller` or `super_admin`), has a society, has a non-empty `upiId`. Same wording as `POST /listings` ("Add a UPI ID in Profile before creating listings" → "Add a UPI ID in Profile before creating a meal plan").
- Kill switch allows this seller (403 `SUBSCRIPTIONS_OFF`).
- `name` required, 2 to 80 characters. `description` up to 500. `foodType` through the existing `parseFoodType(foodType, { required: true })`.
- `pricePerMeal` finite, greater than 0, at most 5000, rounded to 2 decimals.
- `cookDays`: non-empty, unique integers 1 to 7.
- `deliveryMinute`: integer 0 to 1439, and a multiple of 5.
- `noticeHours` in `[6, 12, 24, 48]`.
- `durationsDays`: non-empty, unique, subset of `[3, 7, 10]`.
- `cadences`: non-empty, unique, subset of the three values.
- `fulfilmentMethod` in `["pickup", "seller_delivery"]`.
- `maxSubscribers` null or integer 1 to 500.

Create does, in one transaction: insert the carrier `Listing` (`catalogType: "PLAN"`, `status: "inactive"`, `price: pricePerMeal`, `quantity: 1`, `availabilityMode: "READY_NOW"`, `categories: []`, `tags: []`, `displayOrder: null`, `name`, `description`, `imageUrl`, `foodType`, `pickupLocation`, `sellerId`, `societyId`) and the `MealPlan`. Keep carrier `name`, `description`, `imageUrl`, `foodType`, `pickupLocation`, and `price` in sync on edit. Never change the carrier `status` or `catalogType`.

Plan JSON (shared by seller and buyer endpoints): `id`, `status`, `name`, `description`, `imageUrl`, `foodType`, `pickupLocation`, `pricePerMeal`, `cookDays`, `deliveryMinute`, `noticeHours`, `durationsDays`, `cadences`, `fulfilmentMethod`, `maxSubscribers`, `sellerId`, `sellerName`, `sellerKitchenName` (whatever the listing serializer already exposes for the kitchen), `seatsLeft` (null if no cap), `payAfterAllowedForSeller` (boolean, from the seller's `planPayTiming`). **Do not expose the carrier `listingId`** in buyer-facing plan JSON. It still appears in bill order items; that is fine.

### 10.2 Plans (buyer)

| Method and path | Purpose |
|---|---|
| `GET /meal-plans` | Buyer browse. Plans with `status = "open"` in the caller's society whose seller the kill switch allows, including the caller's own plans. Returns `[]` when nothing qualifies. Optional `?sellerId=`. Subscribing to your own plan stays forbidden. |
| `GET /meal-plans/:id` | One plan. Buyers in the plan's society, or the plan's seller. Otherwise 404. |
| `POST /meal-plans/:id/quote` | Section 7.14. |
| `POST /meal-plans/:id/subscribe` | Section 7.14. |

### 10.3 Subscriptions (buyer)

| Method and path | Purpose |
|---|---|
| `GET /subscriptions/mine` | The caller's subscriptions, newest first. Each includes plan summary, status, counts, next drop, and `billOrderId`. Reconciles each first. |
| `GET /subscriptions/:id` | Full detail: subscription fields, plan summary, all drops with a computed `cutoffAt` and `classification` (`FREE`/`LATE`/`LOCKED`/`NONE`), the bill order summary `{ id, orderNumber, paymentStatus, total }`, and a `canSkipTomorrow` boolean. Buyer or seller of the subscription only. |
| `GET /subscriptions/:id/statement` | Section 8. Buyer or seller. |
| `POST /subscriptions/:id/skip` | 7.6 |
| `POST /subscriptions/:id/pause` | 7.7 |
| `POST /subscriptions/:id/unskip` | 7.8 |
| `POST /subscriptions/:id/cancel` | 7.13 |

### 10.4 Seller operations

| Method and path | Purpose |
|---|---|
| `GET /seller/subscriptions/board?date=YYYY-MM-DD` | The seller's day. Default date is today IST. Returns `{ date, plans: [{ planId, name, totals: { toCook, delivered, skipped }, drops: [{ dropId, subscriptionId, buyerName, flat, tower, status, fulfilmentMethod }] }], tomorrow: { toCook, finalAt }, paymentsToConfirm: [{ subscriptionId, orderId, buyerName, amount, paymentStatus }] }`. `flat` and `tower` come from `buyer.flat` the way seller order cards get the buyer address today (check what `serializeOrderForUser` exposes to the seller). `finalAt` is the cutoff instant of tomorrow's earliest drop. Reconciles the subscriptions it reads. Owner-staff viewers may read (view-only) through the same `kitchenSellerId` rule as `resolveSellerKitchenId`. |
| `GET /seller/subscriptions?planId=&status=` | Subscriber list for a plan. |
| `POST /subscriptions/:id/drops/:dropId/delivered` | 7.9 |
| `POST /subscriptions/:id/drops/:dropId/missed` | 7.9 |
| `POST /seller/subscriptions/deliver-today` | 7.9 |
| `POST /seller/subscriptions/:id/cancel` | 7.13 |

Payment confirmation for packs reuses `POST /payments/:orderId/mark-paid` and `POST /payments/:orderId/confirm`. Payment reminders reuse `POST /orders/seller/reconciliation/orders/:orderId/payment-reminder`. Do not add payment routes.

### 10.5 Pack revenue insights (extend existing seller insights)

**Do not** invent a second insights screen. Extend `lib/sellerInsights.js` and `GET /orders/seller/insights`.

**Dish vs pack split (required):**

- When computing today's `summary.sales`, `itemsSold`, `topItems`, and daily `sales`, **exclude** orders with `type === "subscription_pack"`. Dish insights stay dish-only.
- `recentOrders` may still list pack bills (label them with the order type or plan name) **or** exclude them — prefer exclude from `recentOrders` and show packs only under `mealPlans` to avoid confusion.
- Lifetime empty-state count: keep counting all seller orders (including packs) so a pack-only seller is not shown as "no sales ever" incorrectly; Grok may add `lifetimePackOrderCount` if cleaner.

**Add a `mealPlans` object on the same response:**

```json
"mealPlans": {
  "packSalesPaid": 1200,
  "packsPaidCount": 2,
  "mealsDeliveredCount": 11,
  "mealsDeliveredValue": 1100,
  "outstandingPayAfterAmount": 600,
  "outstandingPayAfterCount": 1,
  "refundDueAmount": 0,
  "refundDueCount": 0,
  "activePacks": 3,
  "topPlans": [
    { "planId": "…", "name": "Lunch thali", "packsPaid": 2, "packSalesPaid": 1200, "mealsDelivered": 11 }
  ]
}
```

**How to build it.** `loadSellerInsights` selects orders by `createdAt` in range. Add `type: { not: "subscription_pack" }` to that `where` so every dish figure (`orders`, `statusBreakdown`, `dailyTrend`, `topItems`, `recentOrders`) is dish-only, and count pack bills separately for the empty-state check. The `mealPlans` block needs **its own queries**, because a bill created on 1 December and confirmed on 20 December must count in a 15 to 25 December range and the `createdAt` query would miss it. Use `sellerConfirmedPaidAt` for pack cash and `SubscriptionDrop.deliveredAt` for meals.

**Definitions (IST range = same `from`/`to` as dish insights):**

| Field | Rule |
|---|---|
| `packSalesPaid` | Sum of `Order.total` for this seller's bills where `type = subscription_pack`, `paymentStatus = seller_confirmed`, and `sellerConfirmedPaidAt` falls in range (that column exists on `Order` and is set at the exact confirm). Round 2 decimals. |
| `packsPaidCount` | Count of those bills. |
| `mealsDeliveredCount` | Count of `SubscriptionDrop` rows for this seller's subscriptions with `status = delivered` and `deliveredAt` in range (system auto-deliver counts). |
| `mealsDeliveredValue` | Sum of per-drop meal value (`subscription.totalAmount / subscription.mealsTotal`, last-meal rounding not required for aggregates — use `round2(pricePerMeal)` snapshot on the subscription). |
| `outstandingPayAfterAmount` | Sum of unpaid bill `total` where subscription `payTiming = PAY_AFTER`, bill not cancelled, `paymentStatus != seller_confirmed`, subscription status in `active` or `ended`. **Not** limited to the date range (current book). |
| `refundDueAmount` | Sum of statement `refundDue` for cancelled paid packs for this seller (current book, not range-limited). Compute with `ledger.js` or the same formula. |
| `activePacks` | Count of `active` subscriptions for this seller (current). |
| `topPlans` | Up to 5 plans by `packSalesPaid` in range. |

**Flutter:** on `seller_insights_panel.dart`, add a compact "Meal plans" section under the existing summary when `mealPlans.packsPaidCount > 0 || mealPlans.activePacks > 0 || mealPlans.outstandingPayAfterCount > 0`. Show paid pack sales, meals delivered, and outstanding pay-after. Hide the section entirely when all are zero and the seller has never had a pack (optional: also when kill switch would not let them create — not required).

**Tests:** extend `tests/seller-insights.test.js` (unit) with fabricated orders/drops: dish-only period unchanged; pack bill completed in range increases `mealPlans.packSalesPaid` but not `summary.sales`; delivered drops in range increase meal counts.

### 10.6 Serialization rules

- Money values are numbers, rounded to 2 decimals.
- `dropDate` stays `YYYY-MM-DD`. Instants are ISO 8601 UTC strings.
- Never include other users' phone numbers in buyer responses. The seller board shows buyer name and flat only, matching what order cards already show.
- The existing `serializeOrderForUser` is used for the bill when the app opens it. Do not fork it.

---

## 11. Notifications

FCM only. No WhatsApp for plans in v1. Every send goes through the existing `notifyAsync` and `flushNotification` pattern, and **must never fail the request**. Add the functions to `utils/notifications.js`.

Extend `sendToUser` with an optional `dataType` (default `"order_update"`). For plan pushes pass `dataType: "subscription_update"`, `orderId` = the bill order id (required by the helper), and `extra: { subscriptionId, recipientRole }`. This keeps one FCM code path.

| Function | To | `notificationType` | Title and body |
|---|---|---|---|
| `notifySubscriptionStarted(sub, plan, buyer)` | seller | `subscription_started` | "New meal plan subscriber" / "{buyer} subscribed to {plan}. Starts {date}." |
| `notifySubscriptionActivated(sub)` | buyer | `subscription_activated` | "Meal plan confirmed" / "Your first meal is on {date}." |
| `notifyDropsSkipped(sub, count, late)` | seller | `drop_skipped` | "Meal skipped" / "{buyer} skipped {n} meal(s). {late ? 'Still counted.' : 'Count updated.'}" |
| `notifyDropMissed(sub, dropDate)` | buyer | `drop_missed` | "Meal not delivered" / "{date} was marked missed. A meal was added at the end of your pack." |
| `notifySellerHoliday(sub, from, to)` | buyer | `seller_holiday` | "Kitchen break" / "No meals {from} to {to}. Your pack end date moved." |
| `notifySubscriptionCancelled(sub, by)` | other party | `subscription_cancelled` | "Meal plan cancelled" / body names who cancelled, and "Settle any refund in chat" when a paid pack has refund due |
| `notifySubscriptionEnded(sub)` | buyer | `subscription_ended` | "Meal plan complete" / pay-after: "Please pay ₹{amount}." else "Buy again any time." |

Existing push types reused for payment: `buyer_marked_paid` (seller), `payment_confirmed` (buyer), `payment_reminder` (buyer). These already work because the bill is a normal order.

Flutter: in the push handlers (`lib/services/push_notification_service.dart`, `order_push_coordinator.dart`, `deep_link_navigation.dart`) add a branch for `type == "subscription_update"` that opens `SubscriptionDetailScreen` (buyer) or the seller plan board (seller). Read those files first and follow their patterns. Keep the existing order branch untouched.

---

## 12. Flutter

Follow the existing structure. Read `lib/services/api_service.dart`, `lib/models/data.dart`, `lib/models/seller_payment_preference.dart`, `lib/screens/add_listing_type_screen.dart`, `lib/screens/seller_preorders_screen.dart` and `lib/screens/buyer_preorders_screen.dart` for patterns. Flutter stays thin: no business rules, only display and calls. The server decides cutoffs; the app shows what the server returns.

### 12.1 New files

| File | Purpose |
|---|---|
| `lib/models/meal_plan.dart` | `MealPlan`, `Subscription`, `SubscriptionDrop`, `PackStatement`, `StatementEntry`, `SellerBoard`, with `fromJson`. Parse unknown enum values defensively. |
| `lib/screens/create_meal_plan_screen.dart` | Seller form (12.2). |
| `lib/screens/seller_meal_plans_screen.dart` | Seller home for plans (12.3). |
| `lib/screens/seller_plan_board_screen.dart` | Today's list, tomorrow count, payments to confirm (12.3). |
| `lib/screens/meal_plans_screen.dart` | Buyer browse list (12.4). |
| `lib/screens/meal_plan_detail_screen.dart` | Buyer plan detail and subscribe (12.4). |
| `lib/screens/my_subscriptions_screen.dart` | Buyer's packs (12.5). |
| `lib/screens/subscription_detail_screen.dart` | Day grid, statement, actions (12.5, 12.6). |
| `lib/widgets/subscription_day_grid.dart` | The grid widget (12.6). |

Add the API methods to `api_service.dart`, one per endpoint in section 10.

### 12.2 Seller creates a plan

Add a **fourth card** to `add_listing_type_screen.dart`: title "Meal Plan", subtitle "Repeat meals for the same families. Weekly or monthly packs.". Add `mealPlan` to the `AddListingOrderType` enum. `_continue()` for that value opens `CreateMealPlanScreen` instead of `AddListingScreen`. Show the card only when `GET /meal-plans/mine` says `canCreate` is true (load once, cache for the screen). Update `test/add_listing_type_screen_test.dart` accordingly.

`CreateMealPlanScreen` is one scrolling form, sections in order:

1. **What you serve:** photo (reuse the listing image upload helper), name, description, Veg or Non-veg (existing food-type widget).
2. **Price:** "Price per meal" in ₹. Live hint under it: "A 7-day pack of 6 meals = ₹600" using the first selected duration and cadence and the selected cook days (compute locally for the hint only; the server is the truth).
3. **Which days do you cook:** seven chips, Mon to Sun. Under the selected days, one short field each: "Monday's dish", "Tuesday's dish", and so on. Placeholder "Rajma". Helper: "The description above is the plate. This is what changes each day." A selected day with an empty dish blocks Publish and shows the field error. Save draft may leave them empty.
4. **Meal time:** time picker in 5-minute steps, label "Delivered or ready by".
5. **Notice for skips:** four choices 6 h, 12 h, 24 h, 48 h. Helper text: "Buyers can skip free until this long before the meal. After that the meal is still charged."
6. **Pack lengths:** chips 3 days, 7 days, 10 days (at least one).
7. **How often:** chips Every day, Every 2nd day, Every 3rd day (at least one).
8. **Pickup or delivery:** two options. Helper: "Delivery means you bring it to the buyer's flat. No extra charge."
9. **Limit subscribers (optional):** number field.
10. Buttons: "Save draft" and "Publish". Publish calls with `publish: true`.

Seller payment timing is **not on this form** (it is seller-wide). Put it on the seller plans screen (12.3) as a setting row.

### 12.3 Seller screens

`SellerMealPlansScreen`:

- Header setting row "When can buyers pay?" with two options: "Always in advance" (`ADVANCE_ONLY`), "Allow repeat buyers to pay after the pack" (`ALLOW_PAY_AFTER`). Saves through `PATCH /auth/me/profile` (`planPayTiming`). Helper text explains new buyers always pay first.
- A card per plan: name, price, status chip, subscriber count, and menu actions Edit, Pause or Open, Close, "Kitchen break" (holiday date range picker).
- Button "Today's meals" opens the board. Button "New meal plan" opens the create screen.

Entry points: add a "Meal plans" tile on the seller dashboard near the Pre-orders block (`seller_dashboard_screen.dart` ~line 1895 to 1990 is the Pre-orders section; add a compact sibling card, only when `canCreate` or the seller already has plans). Keep it small; do not restructure the dashboard.

`SellerPlanBoardScreen`: date selector (Today, Tomorrow, pick a date). For each plan a section with "To cook: N". Each row shows buyer name, flat, a status chip, and a trailing action: Tick (delivered) and an overflow "Not delivered" (missed). A bulk button "Mark all today delivered". A card "Tomorrow: N meals. Final after {time}". A card "Payments to confirm" listing packs with `paymentStatus = buyer_marked_paid` and a "Confirm payment" button (calls the existing confirm route). Each buyer row has "Message" which opens `order_conversation_screen.dart` for the bill order.

### 12.4 Buyer browse and subscribe

Home entry: add a "Meal plans" section to `home_screen.dart` shown only when `GET /meal-plans` is non-empty. Follow the pre-orders section pattern (~line 1550 to 1600): a short horizontal list of plan cards and a "See all" opening `MealPlansScreen`. Do not change the order or ranking of the existing feed. Also add a "My meal plans" tile in `profile_screen.dart` that opens `MySubscriptionsScreen`.

`MealPlanDetailScreen`:

1. Photo, name, description, seller, price per meal, cook days, meal time, notice rule in plain words ("Skip free until 24 hours before. After that the meal is still charged."). Under the description, the week menu: one line per cook day, `Monday · Rajma`.
2. Pickers: pack length (only offered ones), how often (only offered ones), start date (date picker, today to +30 days; disable dates before the server's earliest valid start, which comes from the quote's `START_TOO_SOON` message or a `firstCutoffAt` check).
3. Live preview card from `POST /meal-plans/:id/quote`: "{N} meals · ₹{total} · ends {endDate}", then the `menu` lines for this pack only, for example `Wed 9 Dec · Khichdi`. Refresh on every change, debounce 300 ms. Show server errors inline.
4. Payment choice **only when `canPayAfter` is true** in the quote: "Pay now" (default) or "Pay after my pack". Otherwise show a static line "Pay in advance by UPI".
5. Button "Subscribe". On success, open the existing `PaymentScreen` for `billOrderId` (via `GET /orders/:id`), unless pay-after, in which case go to `SubscriptionDetailScreen` with a "Pay any time" button.

### 12.5 Buyer's packs

`MySubscriptionsScreen`: list of cards. Each card: plan name, a status chip (`Waiting for payment`, `Active`, `Ended`, `Cancelled`), progress "3 of 6 meals", next meal date, and a "Pay now" button when the bill is unpaid (opens `PaymentScreen`). Ended packs show "Buy again" (opens the plan detail with the same choices).

`SubscriptionDetailScreen`, top to bottom:

1. Header with plan, seller, status, "Next meal: Tue 9 Dec, 1:00 PM".
2. Unpaid banner when the bill is unpaid, with "Pay now".
3. The **day grid** (12.6).
4. Buttons: "Skip tomorrow" (only when tomorrow's drop is `FREE`), "Pause…" (date range picker over future scheduled days), "Chat with seller" (opens the bill order's conversation), "Cancel pack".
5. **Pack statement** (section 8) as a simple table: Pack ₹600, Paid, Used so far, Balance, and the entry list with dates, kind, amount, balance. Show "Refund due ₹X. Settle with your seller in chat." when `refundDue > 0`.

Skip and pause flows: call the API without `confirmLate`. If the server returns 409 `LATE_SKIP_NEEDS_CONFIRM`, show a dialog listing the late dates: "These meals are past the {n}-hour notice. You will still be charged for them." with buttons "Keep meals" and "Skip anyway". "Skip anyway" repeats the call with `confirmLate: true`. Refresh the detail after every call and show a snackbar with the result.

### 12.6 Day grid (`subscription_day_grid.dart`)

A calendar-style grid: seven columns Mon to Sun, one row per week, from the week of the first drop to the week of the last drop. Days with no drop are blank (dimmed). Replacement drops appear in later weeks with a small "+" badge. Each cell shows the weekday short name and day number, and a state treatment:

| Drop status | Look | Tap |
|---|---|---|
| `scheduled`, classification `FREE` | outlined, normal | bottom sheet "Skip this meal" |
| `scheduled`, `LATE` | outlined, small clock icon | bottom sheet "Past notice. Skipping still charges this meal" (goes through confirm flow) |
| `scheduled`, `LOCKED` (today, after delivery time) | outlined, lock icon | info only |
| today | extra ring | as above |
| `delivered` | filled green, check, label struck through | none |
| `skipped` | grey, "Skipped" and "moved to {date}" | "Undo" sheet when the server says undo is allowed |
| `skipped_late` | amber, "Skipped, charged" | none |
| `missed` | red tint, "Missed, added to end" | none |
| `cancelled` | grey cross | none |

Add a legend row under the grid. The grid receives the drop list and the server-computed `classification` and `canUndo` for each cell. It does not compute cutoffs itself. Test it with a widget test that renders each status.

### 12.7 Admin

Section 6 (the settings card). No other admin screen in v1. Plan bills show in the existing admin order screens as normal orders; check that `admin_order_detail_screen.dart` and the order list tolerate `type = "subscription_pack"` and show the type label as raw text if unknown.

### 12.8 Existing Flutter behaviour to check, not rewrite

- `payment_screen.dart`: **required v1 change, specified in the next section (12.9).** Not optional.
- `orders_screen.dart` and the order models treat an unknown `type` as regular. Confirm; the lists no longer receive pack bills anyway.
- Deep link and push: a `payment_confirmed` or `buyer_marked_paid` push for a pack bill opens the order. That opens `PaymentScreen` or the order screen. Acceptable in v1.

### 12.9 Payment screen copy for pack bills (D21, required in v1)

**Why.** `PaymentScreen` was written for food orders. Read against a pack bill it says "Payment" with no hint it is a meal plan, offers "I've paid / will pay at pickup", says "Taking you back to Orders" (a pack bill is hidden from Orders, 9.3), and tags the UPI note "SocietyEats Order …". None of that is wrong for a dish and all of it is wrong for a pack.

**Approach.** One getter and a handful of copy switches in the existing screen. No second payment screen, no change to the payment flow, the QR, the UPI intent, or the mark-paid call.

1. Add to `lib/models/data.dart` on `Order`: `bool get isSubscriptionPack => type == 'subscription_pack';`. The `type` field already exists (`final String type`). Keep `isPreOrder` untouched.
2. In `lib/screens/payment_screen.dart` add `bool get _isPack => _order.isSubscriptionPack;` and apply exactly these changes. Everything else stays as it is.

| Where in `payment_screen.dart` | Today | When `_isPack` |
|---|---|---|
| App bar title (~line 614) | `Payment` | `Pay for meal plan` |
| Order summary card (`_buildOrderSummary`, near the order id row ~line 815) | Order id and "Pay to" only | Add two rows above the amount: `Meal plan` = `items.first.food.name` (the carrier listing carries the plan name), and `Meals` = `{quantity} × ₹{unitPrice}` from the first `OrderLineItem` (for example `6 × ₹100`). `OrderLineItem` has `food`, `quantity` and `unitPrice`. Keep the label `Amount` and the total below. Skip the Food, Platform fee, Coupon and Partner delivery lines; packs have none (9.1), and the existing `isPartnerDelivery` branch is already false. |
| UPI transaction note (`_upiPaymentUri`, ~line 176) | `SocietyEats Order {orderId}` | `SocietyEats Meal plan {orderId}` |
| Fallback button when UPI is missing (~lines 664 and 790) | `I've paid / will pay at pickup` (cash: `I've arranged cash payment`) | `I've paid the seller`. The cash wording is unreachable for a pack (always UPI, D17); do not add a cash branch. |
| No-UPI message (`_buildNoUpiMessage`, ~lines 1321 to 1323) | `...Contact them or pay at pickup, then tap below after you have paid.` | Title stays `UPI not available yet`. Body: `This seller has not added a UPI ID yet. Message the seller, pay them directly, then tap below once you have paid.` Packs require a seller UPI ID at subscribe (9.1), so this is a rare fallback. |
| Awaiting-seller card (`_buildAwaitingSeller`, ~line 932) | `The seller will confirm this payment. Taking you back to Orders.` | `The seller will confirm this payment. Your meal plan starts once they confirm.` Keep the title `Awaiting seller confirmation`. For a pay-after pack that is already `active`, the same sentence is wrong. Use `The seller will confirm this payment.` when the screen was opened with an `active` pack. Grok decides how to know: pass an optional constructor argument `packAlreadyActive` (default false) from `SubscriptionDetailScreen`, or omit the second sentence whenever the bill's pack is not `pending_payment`. Prefer the constructor argument. |

3. **Where the screen returns to.** `PaymentScreen` pops with a `PaymentScreenPopResult`, and the Orders list uses that to jump to the top of Orders (`shouldReturnToOrdersTop`). The pack screens must **not** use that. The callers (`MealPlanDetailScreen` after subscribe, and `MySubscriptionsScreen` / `SubscriptionDetailScreen` "Pay now") do this after the pop: reload the subscription and show `SubscriptionDetailScreen` for it. Do not route a pack bill to the Orders tab.
4. **Do not add** pickup, ready-by, delivery OTP, coupon, platform fee, or partner-delivery text to the pack path. The screen has no such lines for a bill today; keep it that way.
5. **Out of scope here.** `order_conversation_screen.dart`, the order detail screen opened from a push, and admin order screens keep their current copy (12.7 and 12.8 only require that they do not crash on `type = "subscription_pack"`).

**Test.** New `test/payment_screen_subscription_pack_test.dart`, following the injection style in `test/payment_provider_screen_test.dart` (`fetchOrder`, `fetchPaymentInfo`, `markPaid` fakes; no network). Build a fake `Order` with `type: 'subscription_pack'`, one item (`Fake Thali`, quantity 6, unit price 100), `paymentMethod: 'upi'`, `status: 'accepted'`, `paymentStatus: 'pending'`. Assert:

- the app bar shows `Pay for meal plan`;
- the summary shows `Meal plan`, `Fake Thali`, `Meals`, and `6 × ₹100`;
- no text contains `pickup` or `Orders`, in the UPI path and in the no-UPI path;
- after mark-paid returns `buyer_marked_paid`, the awaiting card says `Your meal plan starts once they confirm.`;
- with `packAlreadyActive: true` the awaiting card omits that sentence;
- a **regular** order still shows `Payment`, `I've paid / will pay at pickup` (no-UPI path) and `Taking you back to Orders.` unchanged.

Run the existing `test/payment_provider_screen_test.dart` too. It must still pass.

### 12.10 Screen map and exact copy (from the owner-reviewed mockups)

The owner reviewed a visual mockup of every screen below. It lives in Cursor at `.cursor/projects/<workspace>/canvases/meal-plans-ui-mockups.canvas.tsx` and is **not in the repository**, so this section is the written record. It is a layout reference only: colours, fonts and spacing come from the real app theme, and amounts use the rupee sign, not "Rs". Where this page and sections 12.2 to 12.9 disagree, 12.2 to 12.9 win, except for the copy listed in the second table here, which is new and settled.

**Screen map (19 mockups: 9 buyer, 8 seller, 2 shared):**

| Id | Screen | File |
|---|---|---|
| B1 | Home: Meal plans section | `lib/screens/home_screen.dart` |
| B2 | Meal plans list | `lib/screens/meal_plans_screen.dart` |
| B3 | Plan detail and subscribe | `lib/screens/meal_plan_detail_screen.dart` |
| B4 | Payment screen, pack copy | `lib/screens/payment_screen.dart` |
| B5 | Payment screen, after mark paid | `lib/screens/payment_screen.dart` |
| B6 | My meal plans (entry: new tile in `profile_screen.dart`) | `lib/screens/my_subscriptions_screen.dart` |
| B7 | Pack detail: day grid, actions, statement | `lib/screens/subscription_detail_screen.dart`, `lib/widgets/subscription_day_grid.dart` |
| B8 | Pay-after pack, bill unpaid | `lib/screens/subscription_detail_screen.dart` |
| B9 | Skip, late-skip confirm, pause and undo sheets | `lib/screens/subscription_detail_screen.dart` |
| S1 | Add listing: Meal Plan card | `lib/screens/add_listing_type_screen.dart` |
| S2, S3 | Create meal plan (two halves of one scrolling form) | `lib/screens/create_meal_plan_screen.dart` |
| S4 | Seller meal plans home | `lib/screens/seller_meal_plans_screen.dart` |
| S5 | Dashboard card | `lib/screens/seller_dashboard_screen.dart` |
| S6 | Today's meals board | `lib/screens/seller_plan_board_screen.dart` |
| S7 | Kitchen break sheet | `lib/screens/seller_meal_plans_screen.dart` |
| S8 | Insights: Meal plans section | `lib/widgets/seller_insights_panel.dart` |
| G1 | Blocked-action messages (existing dialogs, 9.7) | existing screens |
| G2 | Admin Meal plans switch | `lib/screens/admin/admin_dashboard_screen.dart` |

**Copy and layout that the mockups settled (use these strings):**

| Where | Copy or layout |
|---|---|
| B5 awaiting card | Below the existing card, a secondary button `Back to my meal plan` that opens `SubscriptionDetailScreen` (same destination as 12.9 item 3). |
| B6 card | Name and status chip, seller name, `{done} of {total} meals`, `Next meal: {weekday} {d} {Mon}, {time}`. Unpaid pack: chip `Waiting for payment` and a `Pay now` button. Ended: chip `Ended` and `Buy again`. |
| B8 banner | Title `Pay after your pack`, body `₹{amount} is due. You can pay any time.`, button `Pay any time`. After the pack ends, the title stays and the push (section 11) asks for payment. |
| B9 free skip sheet | Title `Skip this meal`, body `{weekday} {d} {Mon}. No charge. A meal is added at the end of your pack.`, button `Skip`. |
| B9 late confirm dialog | Title `Skip anyway?`, body `These meals are past the {n}-hour notice: {dates}. You will still be charged for them.`, buttons `Keep meals` and `Skip anyway` (as 12.5). |
| B9 pause sheet | Title `Pause meals`, a From and a To date, helper `Skipped meals are added to the end of your pack.` |
| B9 undo sheet | Title `Undo skip`, body `{date} was moved to {newDate}. You can undo until the notice time.`, button `Undo skip`. |
| B7 buttons | `Skip tomorrow`, `Pause...`, `Chat with seller`, `Cancel pack`. Statement rows: `Pack`, `Payment` (`Paid`, `Marked paid`, `Due`), `Used so far`, `Balance`, then the entries table with columns Date, What, Amt, Bal. |
| B7 grid cell labels | `Done`, `Open`, `Late`, `Skip` under the day number, with the legend from 12.6. The dish name (`menuLabel`) sits under that status word. Replacement days carry the `+` badge. |
| B3 week menu | Plan detail lists every cook day as `Monday · Rajma`. The quote card lists only this pack's dates, `Wed 9 Dec · Khichdi`. |
| S2 dishes | One field per selected cook day, label `{Weekday}'s dish`. Publish is blocked while a selected day is empty. |
| S1 | Fourth card `Meal Plan` with a `New` tag. |
| S4 | Setting card titled `When can buyers pay?` with `Always in advance` and `Allow repeat buyers to pay after the pack`. Under the second: `New buyers always pay first.` Buttons at the bottom: `Today's meals` (secondary) and `New meal plan` (primary). Draft plan menu: `Edit`, `Open`, `Close`. Open plan menu: `Edit`, `Pause`, `Close`, `Kitchen break`. |
| S5 | Card `Meal plans` with `{n} active packs - {m} meals to cook today`, buttons `Today's meals` and `Manage`. |
| S6 | Section header `{plan} - To cook: {n}` where `n` counts `scheduled` meals for the date. Delivered meals stay listed below the to-cook rows with a `Delivered` chip. To-cook rows show `Done` and an overflow menu (`Not delivered`). Cards: `Tomorrow: {n} meals` with `Final after {time} today`, and `Payments to confirm` with `Confirm payment` and `Message`. |
| S7 | Sheet `Kitchen break` with From and To dates, helper `Meals in this range are skipped for every subscriber and added to the end of their packs. Buyers get a message.`, buttons `Cancel` and `Start break`. |
| S8 | Section `Meal plans` with four figures: `Pack sales paid ({n} packs)`, `Meals delivered (₹{value})`, `Owed, pay after ({n} pack)`, `Active packs`, then `Top plans` rows with `{n} packs paid - {m} meals delivered`. |
| G1 | The four server messages in 9.7, plus `You still owe a meal plan payment. Pay it before deleting your account.` |
| G2 | Card `Meal plans`, selector `Off` / `Allowlist` / `On`, helper `Off stops new plans and new packs. Packs already running continue.`, field `Allowed sellers (phones)`. |

### 12.11 Look and feel: stay inside the existing app (D22, required)

**Rule.** The new screens are additions to the app you already have. A buyer or seller must not be able to tell which screens are new. If a choice is between matching an existing screen and matching the mockup, match the existing screen. The mockups (12.10) fix **what is on each screen and what it says**, not how it is painted.

**What the app actually has (verified in source):**

- `lib/theme/app_theme.dart` `societyBitesTheme()` is plain Material 3 with Roboto. It defines no colour scheme and no component themes.
- There is no central palette. Screens declare colours as constants or inline hex. The pre-order feature already keeps the brand colours in `lib/widgets/preorder_widgets.dart`: `preorderGreen` (brand green), `preorderBackground` (page), `preorderText`, `preorderMuted`, `preorderBorder`.
- Card style used across the app (see `profile_menu_tile.dart` and `PreOrderCampaignCard`): white fill, rounded corners (about 16), 1 px `preorderBorder` outline, no shadow.
- Page style (see `buyer_preorders_screen.dart`): `Scaffold` and `AppBar` both use `preorderBackground`, app bar text `preorderText`, accents `preorderGreen`, secondary text `preorderMuted`.

**Do:**

1. **Reuse the colours.** Import and use the `preorder*` constants above. Do **not** create a new colour file, a new `ThemeData`, a new `ColorScheme`, a new font, or any new package. Do not edit `app_theme.dart` or `pubspec.yaml` for this feature.
2. **Copy the pre-order screens as the template.** `SellerMealPlansScreen` and `SellerPlanBoardScreen` follow `seller_preorders_screen.dart`. `MealPlansScreen` and `MySubscriptionsScreen` follow `buyer_preorders_screen.dart`. `MealPlanDetailScreen` follows `buyer_preorder_detail_screen.dart`. Same scaffold, app bar, padding, list spacing, loading and empty states, refresh behaviour, and the same primary and secondary button style those screens use. Read them and copy, do not restyle.
3. **Reuse these existing pieces rather than building twins:**

   | Need | Reuse |
   |---|---|
   | Cover photo and placeholder | `PreOrderCoverImage` / `PreOrderCoverPlaceholder` |
   | Money and dates | `formatMoney`, `formatDateTime`, `formatCampaignDate`, `formatTime` |
   | API error text | `cleanApiError` |
   | Status chip | `PreOrderStatusBadge` look (colours and shape). Reuse the same tones that existing order and pre-order chips use for green, amber and red. Do not invent a new tone. |
   | Info and warning banners (unpaid pack, pay-after, awaiting payment) | `StatusBanner` |
   | Empty states | `PreOrderEmptyState` pattern |
   | Home cards | `HomePreOrderCampaignCard` size and layout for the Meal plans row on Home |
   | List cards | `PreOrderCampaignCard` layout for plan and pack cards |
   | Profile entry | `ProfileMenuTile` for the new `My meal plans` tile |
   | Dashboard card | the Pre-orders block and `CreatePreorderCatalogNudge` pattern in `seller_dashboard_screen.dart` |
   | Veg or non-veg picker | `food_type_selector.dart` |
   | Time picker | `simple_time_picker.dart` |
   | Photo pick and upload | `photo_source_sheet.dart` and the existing listing image upload helper |
   | Confirm and cancel dialogs | the style in `order_lifecycle_dialogs.dart` |
   | Chat with seller | `order_messages_button.dart` / `order_conversation_screen.dart` |

4. **One new shared widget file is allowed:** `lib/widgets/meal_plan_widgets.dart`, in the same spirit as `preorder_widgets.dart`. It may hold the small pieces that do not exist yet (plan card body, section header, a status tag if `PreOrderStatusBadge` cannot be reused as is). It must build only from the constants and styles above.
5. **The day grid is the one genuinely new widget** (12.6). Paint it with the same constants: `preorderGreen` for delivered, `preorderBorder` outlines, `preorderMuted` for skipped, and the existing amber and red tones for charged and missed. No new colour.
6. **Navigation.** Use the same `Navigator` style the pre-order screens use. No new bottom-nav tab, no drawer, no new root route, no change to `app_bottom_nav.dart`, `main_shell_screen.dart` or the home feed order. The only entry points are the ones in 12.2 to 12.5: the listing-type card, the dashboard card, the Home row, the Profile tile, and push deep links.
7. **Do not touch** existing screens beyond the listed hook points, and do not refactor them to fit the new ones.

**Acceptance (the owner checks this, not only the tests):**

- Open a pre-order screen and a meal plan screen next to each other on a device. Same app bar, same card shape, same green, same fonts, same button look.
- In `docs/LATEST_HANDOVER.md`, Grok lists for each new screen which existing screen or widget it copied. A screen with no named template is not done.
- No new entries in `pubspec.yaml`, no new file under `lib/theme/`, and no raw colour literal in a new file unless it is the same value as an existing constant, in which case use the constant.

---

## 13. State machines

### 13.1 Plan (`MealPlan.status`)

```
draft ──publish──▶ open ◀──resume── paused
  │                  │                 ▲
  └────────close─────┴──────pause──────┘
                     │
                     └──close──▶ closed (final)
```

Only `open` plans appear in buyer browse and accept subscriptions. `paused` and `closed` never affect running subscriptions.

### 13.2 Subscription

```
(advance) pending_payment ──bill seller_confirmed──▶ active ──no scheduled drops left──▶ ended
              │                                          │
              └──48h unpaid or buyer cancels──▶ cancelled ◀──buyer or seller cancel──┘
(pay after)                                   active (from creation)
```

### 13.3 Drop

```
scheduled ──seller ticks──▶ delivered ◀──────────────┐
    │                           │                      │
    │                           └──seller flags──▶ missed (replacement added)
    ├─buyer skip before cutoff──▶ skipped (replacement added) ──undo──▶ scheduled
    ├─buyer skip after cutoff, confirmed──▶ skipped_late (charged)
    ├─seller holiday──▶ skipped (replacement added)
    ├─cancel──▶ cancelled
    └─24h after drop day ends, no action──▶ delivered (system)
```

### 13.4 Bill order

```
accepted + pending ──buyer mark-paid──▶ accepted + buyer_marked_paid ──seller confirm──▶ completed + seller_confirmed
     │
     └── cancel (pending-payment cancel, stale, or zero charged meals) ──▶ cancelled
```

No other transitions. The order screen cannot move it (section 9.3).

---

## 14. Security and correctness checklist

Grok must satisfy every line before calling the work done.

1. Every route derives the user from the JWT. No id from the body is trusted.
2. Buyer-only actions check `sub.buyerId === req.user.id`. Seller-only actions check `sub.sellerId === req.user.id`. Plan edits check `plan.sellerId === req.user.id`. Return 403 otherwise, 404 when the record is not visible to the caller.
3. Every state change uses a conditional update guarded by the expected current status. Two parallel taps must not double-append replacements or double-activate.
4. Replacement appends and skips run inside a transaction. The `@@unique([subscriptionId, dropDate])` constraint is the last line of defence; catch `P2002` and retry once by recomputing `lastDate`.
5. Cutoff and "today" come from the server clock in IST only. The client never sends "now".
6. Date inputs are validated with `isValidYmd`. Reject ranges over the stated limits.
7. A failed push never fails or rolls back anything.
8. Pack bills never reach Cashfree, cash, WhatsApp, partner delivery, coupons, or stock logic.
9. The carrier listing never appears in public feeds, `My Listings`, bulk listing actions, or `POST /orders`.
10. No secrets, no real phone numbers or UPI IDs in code, tests, docs, or chat. Test data uses obvious fakes (`Fake Buyer`, `+919999000001`, `fake@upi`).
11. Do not hard-code today's date in tests. Build dates relative to a fixed `now` passed into the pure functions.
12. A buyer or seller with an open pack cannot switch place, move the kitchen, approve a move, or delete the account (9.7). The guard does not read `subscriptions_mode`. A user with no packs is unaffected.
13. `PaymentScreen` shows no pickup, ready-by, OTP, coupon, platform-fee or "back to Orders" wording for a pack bill, and a regular order's wording is unchanged (12.9).

---

## 15. Tests

Add these. Run them and report real results. Do not claim a test passed unless you ran it.

### 15.1 Unit tests (no database) in `societybites-backend/tests/`, add to `UNIT` in `scripts/run-tests.js`

- `subscription-schedule.test.js`
  - `generateDropDates`: Worked example A (six dates). `EVERY_DAY`, `EVERY_2ND_DAY`, `EVERY_3RD_DAY`. Start on a non-cook day. Window with no cook day returns an error. Offered lengths are 3, 7, and 10. A window crossing a month and a year boundary.
  - `nextDropDateAfter`: next cook day after Saturday skips Sunday. Step 2 and 3.
  - `istTime`: `addDays` across month and year ends and leap year (2028-02-29). `istInstant` for 00:00 and 23:55. `isoWeekday` of known dates (2026-12-07 is Monday).
  - Cutoff: `FREE`, `LATE`, `LOCKED` at the exact boundary instants (one millisecond before and at the cutoff; one millisecond before and at delivery time).
  - Notice 6, 12, 24, 48 hours, including a cutoff that falls on the previous IST calendar day.
- `subscription-ledger.test.js`: Worked example B end to end (final drops and balances). Rounding with a total that does not divide evenly. Cancel with paid advance gives `refundDue`. Cancel with unpaid bill gives `refundDue = 0` and the bill amount matches charged meals.
- `subscription-setting.test.js`: mode normalisation (missing, junk, uppercase), allowlist parse, `sellerMayOfferPlans` for each mode.
- `subscription-guards.test.js` (no database, fake `db` object with `subscription.count` and `subscription.findFirst`): `pending_payment` and `active` count as open; `ended`, `cancelled` do not. The thrown error has `statusCode` 409 and `code` `OPEN_SUBSCRIPTIONS`. The buyer and seller messages match the table in 9.7. `assertNoUnpaidPackBillsAsBuyer` throws `UNPAID_PACK_BILL` only for an `ended` pay-after pack with an unpaid, uncancelled bill, and passes for a paid or cancelled bill.

### 15.2 Regression tests (database and Express) in `societybites-backend/tests/`, add to `REGRESSION`

`subscription-journeys.test.js`, using fabricated users and the existing test helpers the other regression tests use:

1. With mode `off`, `POST /meal-plans` returns 403 `SUBSCRIPTIONS_OFF`. Set mode `on` for the rest.
2. Seller creates and opens a plan. `GET /meal-plans` as a same-society buyer lists it. A different-society buyer does not see it. The carrier does not appear in `GET /listings` for anyone, including the seller with `catalogType=all`.
3. `POST /orders` with the carrier listing returns 400 `PLAN_NOT_ORDERABLE`.
4. `POST /listings` with `catalogType: "PLAN"` is rejected. `PATCH` and `DELETE` on the carrier id return 400 `PLAN_CARRIER`.
5. Buyer subscribes (advance). The subscription is `pending_payment`. A bill exists with `type = subscription_pack`, `accepted`, `upi`, `direct_upi`, total = meals × price. The bill is absent from `GET /orders?role=buyer` and from the seller kitchen scopes but present at `GET /orders/:id`.
6. Subscribing again to the same plan returns 409 `ALREADY_SUBSCRIBED`.
7. Buyer `mark-paid`, seller `confirm`. The subscription becomes `active`. The bill becomes `completed`. Drops exist.
8. Skip before cutoff creates a replacement and keeps counted meals equal to `mealsTotal`. Skip after cutoff without confirm returns 409. With confirm it is `skipped_late` and no replacement is added. Skip after delivery time returns 400 `MEAL_LOCKED`. Undo works when allowed and fails after a late skip.
9. Pause over a range with mixed free and late days: 409 first, then success with `confirmLate`.
10. Seller marks delivered and missed. Missed adds a replacement. Another seller (not the plan's) gets 403.
11. Drive the clock: reconcile with a `now` past the last drop day plus 24 hours auto-delivers and ends the subscription. Provide a testable `now` parameter on `reconcileSubscription`; do not mock global time.
12. Buyer cancel when pending: bill `cancelled`. Buyer cancel when active and paid: bill untouched, statement shows `refundDue`. Pay-after bill is adjusted to charged meals.
13. `PAY_AFTER` rejected for a first-time buyer and when the seller is `ADVANCE_ONLY`. Allowed for a repeat buyer with a paid ended pack and no unpaid bill.
14. Seller holiday skips all active subscribers' drops in range and appends replacements.
15. `PATCH /orders/:id/status` on a bill returns 400 `SUBSCRIPTION_BILL`. `POST /reviews` for a bill is rejected.
16. A push or WhatsApp failure does not fail any call above (stub the messaging layer the way `notifications-payload` tests do).
17. **Buyer place switch.** A buyer with a `pending_payment` or `active` pack selects a saved place in a different society: 409 `OPEN_SUBSCRIPTIONS`, `User.societyId` and `User.flatId` unchanged. Same result for a different flat in the same society. Selecting the already selected place returns 200. After the buyer cancels the pack, the same switch succeeds.
18. **Kitchen move.** A seller with an open subscriber on any plan: `POST` of a kitchen move request returns 409 `OPEN_SUBSCRIPTIONS`. With no open subscriber the request is accepted. If a subscriber arrives after a pending request, admin approve returns 409 and the seller's society is unchanged. On a successful approve, the seller's `MealPlan.societyId` equals the new society and the carrier listing's `societyId` matches it.
19. **Account deletion.** A buyer with an open pack and a seller with an open subscriber each get 409 `OPEN_SUBSCRIPTIONS` and nothing is anonymised (phone, name and listings unchanged). A buyer with an `ended` pay-after pack and an unpaid bill gets 409 `UNPAID_PACK_BILL`. After the packs end or are cancelled and the bill is paid, deletion succeeds and the seller's draft, open and paused plans become `closed`.
20. The guards run with `subscriptions_mode = off`, and a normal buyer or seller with no packs moves and deletes exactly as before (run the existing `buyer-addresses`, `kitchen-move` and account-deletion tests unchanged).
21. **Cleanup order.** The new test deletes its own rows in FK order: `SubscriptionDrop` (cascades from `Subscription`), `Subscription`, `MealPlan`, then orders, then listings, then users. `Subscription.billOrderId` and `MealPlan.listingId` have no cascade, so `order.deleteMany` and `listing.deleteMany` fail while a subscription or plan still points at them.
22. **Seller stats and insights exclude packs.** After a pack bill is confirmed, `GET /orders/seller/stats` revenue, `totalOrders` and `statusCounts` are unchanged, `pendingPaymentConfirmations` counted the bill while it was waiting, and `GET /orders/seller/insights` dish figures are unchanged while `mealPlans.packSalesPaid` rises.

### 15.3 Flutter tests in `test/`

- `meal_plan_model_test.dart`: JSON parsing with unknown enum values.
- `subscription_day_grid_test.dart`: renders every drop status; shows the "+" badge on a replacement; blank cells for non-cook days.
- `payment_screen_subscription_pack_test.dart`: pack copy on `PaymentScreen`, and a regular order unchanged (12.9).
- `add_listing_type_screen_test.dart`: fourth card appears only when `canCreate` is true.
- `create_meal_plan_screen_test.dart`: form validation (needs at least one cook day, one duration, one cadence).

Run from the repo root: `flutter test`. Backend: `npm run test:unit` and, with a database the owner has approved, `npm run test:regression` from `societybites-backend`. If you cannot run something, say so.

---

## 16. Implementation order

Do these as separate, reviewable slices. Stop and report after each. Do not start the next slice if a test in the current slice fails.

1. **Schema and settings.** Prisma models (including `Subscription.reconciledAt`), migration file, `planPayTiming`, `subscriptionSetting.js`, admin settings API, unit test. Also update `societybites-backend/scripts/cleanup-test-data.js`: before its `order.deleteMany` and `listing.deleteMany` calls, delete `Subscription` rows (and `MealPlan` rows) that belong to the test orders, listings and users it already selects. Without that, the script fails on a foreign key as soon as a test pack exists, and it is run against UAT. No migrate against live / production; UAT is fine when the owner says so.
2. **Pure core.** `istTime.js`, `schedule.js`, `ledger.js` and their unit tests (Worked examples A and B).
3. **Plans.** `routes/mealPlans.js` (create, edit, status, mine, browse, get), carrier guard middleware, `catalogListWhere` and `isRegularMarketplaceListing` edits, `POST /orders` plan guard, stats exclusions. Regression steps 1 to 4.
4. **Subscribe and pay (includes pay-after).** `billOrder.js`, subscribe and quote with `canPayAfter`, list-hiding edits, order lifecycle guards, payment confirm hook, activation, reviews guard. Regression steps 5 to 7, 13, 15.
5. **Day-to-day + reconcile cron.** Skip, pause, undo, seller delivered and missed, deliver-today, board endpoint, reconcile, cancel, holiday, statement, notifications, `subscriptionReconcileJob.js` started from `index.js`. **Move and delete guards (9.7)** ship in this slice, not earlier, because they are only fair once cancel exists: a person who is blocked must have a way to end the pack. Regression steps 8 to 14, 16, 17 to 20, plus a unit test that `runSubscriptionReconcileOnce` cancels a stale unpaid advance pack and the `subscription-guards.test.js` unit test.
6. **Pack revenue insights.** Extend `sellerInsights.js` + Flutter `seller_insights_panel.dart` per section 10.5. Unit tests in `seller-insights.test.js`.
7. **Flutter seller.** Models, API methods, create screen, seller plans screen (including pay-after setting), board, add-listing card, dashboard tile, admin card.
8. **Flutter buyer.** Browse, detail and subscribe (pay now / pay after when allowed), my packs, detail with grid and statement, push deep links, profile and home entries. **Payment screen copy for pack bills (12.9)** and its test. Confirm the place switcher, kitchen move request, and delete-account dialog show the server message for `OPEN_SUBSCRIPTIONS` and `UNPAID_PACK_BILL` (9.7).
9. **Docs.** Section 18.

---

## 17. Extension points (build nothing for these in v1, but do not block them)

| Future feature | Where it plugs in |
|---|---|
| Instalments or pay-each-day | `Subscription.payTiming` gets new values; the bill becomes several `Order` rows or one bill with partial payments. `billOrderId` would become a relation list. Keep bill creation in `billOrder.js`. |
| Pack discounts or coupons | `totalAmount` and the ledger's last-meal rounding rule already allow a total that is not `meals × price`. |
| Buyer approval or seller approval | Add a `pending_approval` subscription status before `pending_payment`. |
| Partner delivery for plans | `Subscription.fulfilmentMethod` already snapshots. Create a `DeliveryTask` per drop later. |
| Autopay (UPI mandate) | New payment provider behind `lib/payments/providers.js`. Needs owner approval of a vendor. |
| Custom weekdays per buyer | Move `cookDays` selection from plan-only to a per-subscription snapshot (already snapshotted). Add a `buyerDays` array. |
| Variants and add-ons | Plan items table. The bill item becomes several rows. |
| Cross-society buyers | Reuse `authorizeListingForBuyer` on the carrier listing and widen the `GET /meal-plans` filter. |
| "Ending soon" reminder | Extra notify inside the reconcile job when last scheduled drop is within N days. |
| Hard due date for pay-after | Add `dueAt` on the bill or subscription; cron flags overdue and optionally blocks new packs sooner. |
| Leader-elected cron / worker process | Only if multi-replica duplicate work becomes a problem. |
| Plan reviews | Allow reviews on a pack bill after the subscription is `ended`. |
| Buyer swaps two dishes inside one pack (v2) | Exchange `menuLabel` on two future `scheduled` drops of the same subscription. Dates, cook days, price, and other buyers stay unchanged. No v1 route. See 7.17. |

---

## 18. Docs to update when the code is actually built

Per `AGENTS.md`, in the same change as the code, and only with what the code does:

- `docs/PROJECT_STATUS.md`: Meal plans row, with what is and is not wired.
- `docs/ARCHITECTURE.md`: the new modules, the carrier listing, the bill order type.
- `docs/DATABASE_REFERENCE.md`: three new tables, `User.planPayTiming`, new `Listing.catalogType` and `Order.type` values, the partial unique index.
- `docs/API_REFERENCE.md`: every route in section 10.
- `docs/DECISION_LOG.md`: replace the "design only" entry with the shipped one.
- `docs/KNOWN_ISSUES.md`: the gaps in section 9.8. Also record that account deletion, buyer place switch and kitchen move now check open packs (9.7).
- `docs/ENVIRONMENT_SETUP.md`: document optional `SUBSCRIPTION_RECONCILE_INTERVAL_MS`, `SUBSCRIPTION_RECONCILE_BATCH_SIZE`, `SUBSCRIPTION_RECONCILE_DISABLED`.
- `docs/LATEST_HANDOVER.md` and `docs/ROADMAP.md`.

---

## 19. Rollout

1. Owner applies the migration on a chosen database.
2. Deploy API and web with `subscriptions_mode` missing (off). Nothing changes for any user.
3. Owner sets the admin card to **Allowlist**, adds one test seller phone. Test with two fake accounts end to end, including a real UPI payment of a small amount between two people the owner trusts.
4. Move to **On** only when the owner is satisfied.
5. Rollback is the switch (Off). Running packs continue by design. No data migration is needed to roll back.

---

## 20. Assumptions Grok must follow, and owner questions parked

Assumptions already decided above and repeated so nothing is guessed:

- Notice choices are exactly 6, 12, 24, 48 hours.
- A seller holiday is in v1 (7.10) and a seller can flip a drop to missed.
- Buyers see the whole pack in the grid and have a "Skip tomorrow" shortcut.
- A late skip is allowed with confirmation and is charged. A skip after delivery time is not allowed.
- Platform fee is zero on packs. If the owner later wants a fee, charge it once on the bill.

Parked for the owner (do not build, do not decide): whether a buyer can hold two packs of the same plan (v1 says no), whether pay-after needs a hard due date (v1 has none — D18), and whether to show plans to buyers in neighbouring societies.

**Owner decisions locked 29 November 2026:** in-process reconcile cron is in v1 (D14); pack revenue insights are in v1 (D19); pay-after option stays in v1 (D5 / D18); buyer place switch, kitchen move and account deletion are blocked while a pack is open (D20); payment screen copy for pack bills is in v1 (D21); every new screen must match the existing app, with no new theme or navigation (D22); each cook day has its own dish name, and the buyer sees the dishes on their pack dates (D23).

Not added to v1: a delivery address snapshot on the subscription (not needed, because a flat change is blocked while a pack is open), a morning "meals to cook today" push, an admin list of plans and packs, and a buyer swap or shuffle of dishes (version 2; the drop's `menuLabel` is the hook, section 7.17).
