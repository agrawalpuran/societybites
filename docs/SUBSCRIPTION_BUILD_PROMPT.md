# Meal plans: build instructions for the coding assistant

Owner pastes a short message that points at this file and names one slice (see the bottom of this file for the list). Follow every rule below. This file is instructions only; the design is `docs/SUBSCRIPTION_MEAL_PLANS_DESIGN.md`.

You are implementing "Meal plans" (food subscriptions) in SocietyEats, an existing production app (Flutter app in `lib/`, Node/Express + Prisma/Postgres backend in `societybites-backend/`). The repo is still named societybites. The design is finished and owner-approved. Build it exactly, inside the existing code, one slice at a time. Do not redesign.

## Read first, in this order, completely, before writing any code

1. `AGENTS.md` and `.cursor/rules/general-project-rules.mdc`
2. `docs/LATEST_HANDOVER.md`, `docs/PROJECT_CONTEXT.md`, `docs/ARCHITECTURE.md`, `docs/PROJECT_STATUS.md`, `docs/KNOWN_ISSUES.md`, `docs/API_REFERENCE.md`, `docs/DATABASE_REFERENCE.md`
3. `docs/SUBSCRIPTION_MEAL_PLANS_DESIGN.md`: the spec. Read all of it, every section. Source code wins over older docs (`docs/01` to `docs/17` are history).

## What you are building (summary only; the spec is the truth)

- A seller publishes a meal plan: a carrier `Listing` with `catalogType = "PLAN"`, `status = "inactive"` forever, plus a one-to-one `MealPlan` row. The description is the common plate. `dayMenu` names the dish for each cook day (D23). A buyer in the same society subscribes to a pack (3, 7 or 10 days; every day, every 2nd or every 3rd day) and sees those dish names on their own dates. The pack bill is a normal `Order` with `type = "subscription_pack"`, paid by direct UPI through the existing payment flow.
- Day to day: the buyer skips, pauses and undoes; the seller marks delivered or missed and runs holidays. An in-process reconcile cron (every 15 minutes) settles packs. Pay-after for repeat buyers. Pack revenue insights. Admin kill switch (off, allowlist, on).
- A buyer's place switch, a kitchen move and account deletion are blocked while a pack is open (D20).

## Decisions are settled

D1 to D22 in section 2 of the spec. Do not reopen, reinterpret or "improve" them. If the spec conflicts with the actual code, or something is ambiguous, STOP and ask the owner. Do not guess. Do not silently deviate. If you must deviate, list it in your report.

## Hard rules (from AGENTS.md; they apply to every line you write)

- Extend existing modules. Do not add a second service, API or widget for the same job.
- Smallest change that satisfies the spec. No refactors of unrelated code. No drive-by cleanup.
- Keep existing API contracts and order status values stable. `preparing` and `picked_up` are retired. Only touch existing routes at the exact hook points the spec lists (section 9).
- Identity (userId, seller, buyer, society) comes from the verified JWT on the server. Validate on the server. The Flutter app is not a security boundary.
- WhatsApp and FCM failures must never fail an order, a payment or a status change. Notify through the existing `notifyAsync` pattern. No WhatsApp for plans in v1.
- No new payment vendor, host, package or paid service. Direct UPI stays the default.
- NEVER open, print, copy or paste any `.env` file, token, database URL, key or secret. Do not put secrets in code, docs, logs or chat. Do not open the tracked APNs key file.
- Preserve the owner's uncommitted work. The working tree already has uncommitted changes (docs, `pubspec.yaml`, backend files). Do NOT run `git reset`, `git checkout --`, `git clean`, or drop a stash. Do NOT commit or push. The owner does that.
- Do not edit `pubspec.yaml` or `lib/theme/app_theme.dart` for this feature.

## Database safety (critical)

- The owner's `societybites-backend/.env` already points at UAT. `DATABASE_URL` and `DIRECT_URL` in that file are the UAT database. Do not ask the owner to confirm this again.
- Do not open, print, copy, or paste that `.env` file or any connection string. Use the variables the tools already load. In a report, say "UAT" only. Do not name the host.
- Do not change `DATABASE_URL`, `DIRECT_URL`, or any other env file. Do not point a command at another database. Production must never be touched.
- `20261127120000_meal_plans` is already applied on UAT. Run a slice's database tests without asking. For meal-plan journeys run `node scripts/run-tests.js subscription-journeys` from `societybites-backend`. Do not run the full `npm run test:regression` suite: on this UAT it already has failures in older order and pre-order tests that are not part of this feature. A failure in `subscription-journeys` is a real failure. A failure in those older suites is not a reason to change meal-plan code.
- Never run `prisma migrate reset`, `prisma db push`, or `prisma migrate dev`. Do not run `npm start`.
- Tests use fabricated data only (names like "Fake Person", test phones, no real people). Tests clean up in foreign-key order (spec 15.2 step 21).

## UI rule (D22, spec 12.10 and 12.11)

- New screens must look like the existing app: same theme, same colours (the `preorder*` constants in `lib/widgets/preorder_widgets.dart`), same cards, app bars, buttons and spacing.
- Copy the pre-order screens as templates and reuse the shared widgets the spec lists.
- No new theme, colour file, font, package, bottom tab or navigation structure.
- Exact screen copy is in 12.9 and 12.10. In your report, name the existing screen or widget each new screen was copied from. A screen with no named template is not done.

## How to work

- Do ONLY the slice the owner names. Stop when it is done.
- Before coding: list the files you will create and edit, and the spec sections they come from.
- Inspect the real code first (route, lib module, Prisma model, screen) and match its style, error handling, logging and naming. Use the spec's exact file names and API shapes.
- Write the tests the spec lists for that slice (section 15). Unit tests go in `societybites-backend/tests` and into the `UNIT` list in `scripts/run-tests.js`; regression tests into `REGRESSION`. Flutter tests go in `test/`.
- Run what you can: `npm run test:unit` in `societybites-backend`, `flutter test` at the repo root, and `node scripts/run-tests.js subscription-journeys` for meal-plan database tests. The `.env` database is UAT. This is Windows PowerShell: do not chain commands with `&&`; use `;` or separate commands.
- The test runner already stops a suite after 2 minutes (`TEST_TIMEOUT_MS` defaults to `120000` in `scripts/run-tests.js`). Do not set a longer timeout. Do not retry with 20 minutes. If `subscription-journeys` is killed at 2 minutes, stop and report the stall. The journey does not need a long wait.
- NEVER claim a test passed unless you ran it and saw the result. Say plainly what you could not run (for example no device for a UI check).
- "It compiles" is not done. Run the existing tests the slice could affect and report any that changed.

## Definition of done for each slice

1. The spec for that slice is implemented completely, and nothing from later slices.
2. The slice's tests exist and pass, and existing tests still pass (or you listed exactly which fail, why, and whether they failed before your change).
3. Docs updated in the same change: `docs/PROJECT_STATUS.md`, `docs/LATEST_HANDOVER.md`, plus `ARCHITECTURE`, `DATABASE_REFERENCE`, `API_REFERENCE`, `DECISION_LOG`, `KNOWN_ISSUES`, `ROADMAP` when the slice affects them. Document what the code does now, not plans. Append to files that carry the owner's uncommitted edits; do not rewrite them.
4. A report in this format:
   - Files created / edited (one line each)
   - Spec sections implemented
   - Tests run, with the real results; tests not run, and why
   - Deviations from the spec, if any, and why
   - Existing screens or widgets used as templates (UI slices)
   - Risks, open questions, and what the owner should check by hand
5. Stop. Wait for the owner's approval before the next slice.

## The 9 slices (spec section 16)

| Slice | Name |
|---|---|
| 1 | Schema and settings: Prisma models, hand-written migration, `planPayTiming`, `subscriptionSetting.js`, admin settings API, unit test, `cleanup-test-data.js` update |
| 2 | Pure core: `istTime.js`, `schedule.js`, `ledger.js` and unit tests (worked examples A and B) |
| 3 | Plans: `routes/mealPlans.js`, carrier guard, `catalogListWhere` and `isRegularMarketplaceListing` edits, `POST /orders` plan guard, stats exclusions. Regression steps 1 to 4 |
| 4 | Subscribe and pay (includes pay-after): `billOrder.js`, subscribe and quote, list-hiding edits, order lifecycle guards, payment confirm hook, activation, reviews guard. Regression steps 5 to 7, 13, 15 |
| 5 | Day-to-day and reconcile cron: skip, pause, undo, delivered, missed, deliver-today, board, reconcile, cancel, holiday, statement, notifications, `subscriptionReconcileJob.js`, move and delete guards (9.7). Regression steps 8 to 14, 16, 17 to 20 |
| 6 | Pack revenue insights: `sellerInsights.js` and `seller_insights_panel.dart` (10.5) |
| 7 | Flutter seller screens, models, API methods, add-listing card, dashboard card, admin card |
| 8 | Flutter buyer screens, push deep links, home and profile entries, payment screen copy (12.9) and its test, server-message checks (9.7) |
| 9 | Docs (section 18) |

## Copy-paste messages (one new chat per slice)

Open a new chat. Paste one block below, unchanged. Do not commit. Check the report before the next chat.

### Slice 1

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Then do SLICE 1 only: schema, migration file, planPayTiming, subscriptionSetting.js, admin settings API, unit test, and the cleanup-test-data.js update.
First read the files it lists and tell me in 10 lines or fewer what you understood and any conflict between the spec and the code. Do not run any database command until I confirm the target is UAT.
```

### Slice 1 again, because it was skipped

Use this instead of the slice 1 message above when slice 2 is already in the repo and slice 1 is not. Slice 3 cannot start until this one is done.

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slice 1 was never written. Slice 2 is already in this repo and must stay as it is. Do not edit lib/subscriptions/istTime.js, schedule.js, or ledger.js, and do not edit their tests.
Do SLICE 1 only: Prisma models (MealPlan, Subscription, SubscriptionDrop, Subscription.reconciledAt), the hand-written migration prisma/migrations/20261127120000_meal_plans/migration.sql, User.planPayTiming, lib/subscriptions/subscriptionSetting.js, the admin settings API fields, the unit test, and the cleanup-test-data.js update. Follow docs/SUBSCRIPTION_MEAL_PLANS_DESIGN.md sections 5 and 6.
First read the files the build prompt lists and tell me in 10 lines or fewer what you understood and any conflict between the spec and the code. Do not run any database command until I confirm the target is UAT. Do not start slice 3.
```

### Slice 2

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
Do SLICE 2 only: pure core (istTime.js, schedule.js, ledger.js and their unit tests, worked examples A and B).
```

### Slice 3

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices 1 and 2 are already in the working tree as local, uncommitted files. Do not edit them except where slice 3 must call them. Do not commit or push anything.
The migration 20261127120000_meal_plans is written and has not been applied. Do not run any database command until I confirm the target is UAT. Do not run npm start.
Do SLICE 3 only: plans (routes/mealPlans.js, carrier guard, catalog filters, POST /orders plan guard, stats exclusions, regression steps 1 to 4).
```

### Slice 4

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
societybites-backend/.env already points at UAT. Use it. Do not ask me to confirm the database, do not open or print .env, and do not change it. Do not commit.
Do SLICE 4 only: subscribe and pay, including pay-after (billOrder.js, subscribe and quote, payment confirm hook, activation, reviews guard, regression steps 5 to 7, 13, 15).
```

### Slice 5

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
societybites-backend/.env already points at UAT. Use it. Do not ask me to confirm the database, do not open or print .env, and do not change it. Do not commit.
Do SLICE 5 only: day-to-day and the reconcile cron (skip, pause, undo, delivered, missed, holiday, cancel, statement, notifications, move and delete guards).
```

### Slice 6

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
societybites-backend/.env already points at UAT. Use it. Do not ask me to confirm the database, do not open or print .env, and do not change it. Do not commit.
Do SLICE 6 only: pack revenue insights (sellerInsights.js and the Meal plans section in seller insights).
```

### Slice 7

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
societybites-backend/.env already points at UAT. Use it. Do not ask me to confirm the database, do not open or print .env, and do not change it. Do not commit.
Do SLICE 7 only: Flutter seller screens, models, API methods, add-listing card, dashboard card and admin card.
```

### Slice 8

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
societybites-backend/.env already points at UAT. Use it. Do not ask me to confirm the database, do not open or print .env, and do not change it. Do not commit.
Do SLICE 8 only: Flutter buyer screens, home and profile entries, push deep links, and the payment screen copy for pack bills.
```

### Slice 9

```text
Read docs/SUBSCRIPTION_BUILD_PROMPT.md completely and follow every rule in it.
Slices before this one are done and tested. Read docs/LATEST_HANDOVER.md to see what exists.
societybites-backend/.env already points at UAT. Use it. Do not ask me to confirm the database, do not open or print .env, and do not change it. Do not commit.
Do SLICE 9 only: docs (section 18 of the design).
```
