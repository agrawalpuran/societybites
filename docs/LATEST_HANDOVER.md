# Latest handover

## 30 November 2026 — Seller sees their own meal plan on Home

`GET /meal-plans` includes the caller's own open plans in their society. The wide-browser Home passes those plans into its Meal plans row, under pre-orders. The seller storefront and My Listings (All, plus a Meal plans tab) show them too. Opening a plan that is already on screen paints it at once. The detail page still refreshes from `GET /meal-plans/:id`, and that call is slow on UAT because the database allows one query at a time. On a buyer's plan page the cadence heading is "How often you get a meal", with a line that it follows the kitchen's cook days. The seller form heading is "How often buyers get a meal", with the same explanation under it. Chip labels are "Every cook day", "Every 2nd cook day", and "Every 3rd cook day". When the signed-in user is the seller, the page does not ask for a pack quote. `POST /meal-plans/:id/subscribe` and `POST /meal-plans/:id/quote` still return 403 when the buyer is the plan's seller. This work is committed on `feature/subscription-meal-plans`, branched from `main` at `1a322bd` (Enhancement 26-Nov). `main` is unchanged. `subscription-journeys` was not run.

## 29 November 2026 — Meal plans slice 9: docs

The knowledge base now describes the code in the working tree. Offered pack lengths are 3, 7, and 10. `MealPlan.dayMenu` is the dish name for each cook day, and each new meal row copies it to `menuLabel`. Buyer swap of two dishes inside one pack is version 2 and is not built. `docs/API_REFERENCE.md` lists the meal-plan, subscription, and seller subscription routes. `docs/ENVIRONMENT_SETUP.md` names `SUBSCRIPTION_RECONCILE_INTERVAL_MS`, `SUBSCRIPTION_RECONCILE_BATCH_SIZE`, and `SUBSCRIPTION_RECONCILE_DISABLED`. `docs/KNOWN_ISSUES.md` records the section 9.8 gaps and that place switch, kitchen move, and account deletion check open packs. No application code changed. Nothing was committed. `subscription-journeys` was not run.

## 29 November 2026 — Meal plans slice 8: Flutter buyer screens

Buyers see Meal plans on Home when `GET /meal-plans` returns plans, and My meal plans on Profile. The plan screen shows the week menu (`Monday · Rajma`) and a quote for this pack only (`Wed 9 Dec · Khichdi`). Subscribe opens the existing payment screen for an advance pack, then the pack screen. Pay after, when the quote says `canPayAfter`, opens the pack screen with Pay any time. The pack screen shows the day grid, skip, pause, undo, cancel, chat, and the statement. The grid prints `menuLabel` under the day and a `+` on a replacement. It uses the server `classification` and `canUndo`. Pack detail now includes `sellerName`. Each drop includes `canUndo` when a free skip still has its replacement meal. A push with data type `subscription_update` opens the pack for a buyer and the seller board for a seller. Payment screen copy for a pack bill is in. Place switch, kitchen move, and delete-account already show the server error text, including `OPEN_SUBSCRIPTIONS` and `UNPAID_PACK_BILL`. Swap and shuffle are not built. `flutter test` of `subscription_day_grid_test.dart`, `payment_screen_subscription_pack_test.dart`, and `payment_provider_screen_test.dart` passed, 7 tests. The full Flutter suite and a device were not used. `subscription-journeys` was not run. Nothing was committed.

Templates: `MealPlansScreen` and `MySubscriptionsScreen` follow `buyer_preorders_screen.dart`. `MealPlanDetailScreen` follows `buyer_preorder_detail_screen.dart`. `SubscriptionDetailScreen` uses that page colour, cards, and buttons. The Home row copies `HomePreOrderCampaignCard`. The Profile tile is `ProfileMenuTile`.

## 29 November 2026 — Meal plans slice 7: Flutter seller screens

Sellers can open a meal plan from a fourth Add Listing card, titled Meal Plan with a New tag, only when `GET /meal-plans/mine` says `canCreate`. The create form is one scroll: photo, name, description, veg or non-veg, price, cook-day chips, one dish field per selected day, meal time, skip notice, pack lengths, cadence, pickup or delivery, and an optional subscriber cap. Publish stays disabled in the client until every selected cook day has a dish name of at least 2 characters. Save draft may leave those names empty. The seller plans screen sets `planPayTiming`, lists plans, and opens today's board. Draft menus are Edit, Open, Close. Open menus add Pause and Kitchen break. The dashboard card shows active packs and meals to cook today, with Today's meals and Manage. The admin dashboard has a Meal plans card: Off, Allowlist, On, and allowed seller phones. Buyer screens are not in this slice. `flutter test` of `meal_plan_model_test.dart`, `create_meal_plan_screen_test.dart`, and `add_listing_type_screen_test.dart` passed, 15 tests. The full Flutter suite and a device were not used. `subscription-journeys` was not run. Nothing was committed.

Templates: `SellerMealPlansScreen` and `SellerPlanBoardScreen` follow `seller_preorders_screen.dart` (same app bar, page colour, cards, empty state). `CreateMealPlanScreen` follows that page and reuses `FoodTypeSelector`, `showPhotoSourceSheet`, `showSimpleTimePicker`, and `AppHeader`. The Add Listing card copies `_TypeCard`. The dashboard card sits beside the Pre-orders block. The admin card sits with the other settings cards.

## 29 November 2026 — Meal plans slice 6: pack revenue insights

`GET /orders/seller/insights` still returns dish figures for the selected range. Those figures omit `subscription_pack`. The same response adds `mealPlans`: pack cash confirmed in the range (`sellerConfirmedPaidAt`), meals delivered in the range (`deliveredAt` and `pricePerMeal`), current outstanding pay-after, current refund due from the pack statement, active packs, and up to five plans. A pack bill does not increase `summary.sales`. The seller insights panel shows a Meal plans section under the summary when paid packs, active packs, or outstanding pay-after are above zero. Seller payment reconciliation still includes pack bills. `npm run test:unit` passed, including `seller-insights`. `flutter test test/seller_insights_test.dart` passed, 6 tests. `subscription-journeys` was not run. Nothing was committed.

## 29 November 2026 — Meal plan week menu

`MealPlan.dayMenu` stores one dish name for each cook day. A plan cannot be published, or moved to `open`, until every selected cook day has a name. A draft may omit names. `POST /meal-plans/:id/quote` returns `menu` for the dates in that pack. Each new `SubscriptionDrop`, including a replacement, copies that day's name into `menuLabel`. Later edits do not rewrite labels already stored. Swap and shuffle are not built. Migration `20261129120000_meal_plan_day_menu` adds `MealPlan.dayMenu` and `SubscriptionDrop.menuLabel`. `npx prisma migrate deploy` applied it on UAT host `aws-1-ap-southeast-2.pooler.supabase.com` on 29 November 2026. `20261127120000_meal_plans` was not edited. Nothing was committed.

## 29 November 2026 — Meal plans slice 5: day-to-day code, journey not verified

Skip, pause, undo, delivered, missed, deliver-today, the seller board, reconcile, cancel, holiday, and the pack statement are in the API. `GET /subscriptions/mine` and `GET /subscriptions/:id` are mounted. The reconcile job starts from `index.js` after listen and does not start when `NODE_ENV` is `test` or `SUBSCRIPTION_RECONCILE_DISABLED=true`. Place switch, kitchen move submit and approve, and account deletion refuse an open pack. Approve also moves `MealPlan.societyId`. Deleting a seller closes draft, open, and paused plans. `npm run test:unit` passed in this session, including `subscription-guards` and `subscription-reconcile`. `subscription-journeys` was not verified. A 2-minute run was killed before subscribe. The runner printed `PASS` because a killed child has no error text. The line `subscription journey steps 1 to 20 passed` was not printed. `buyer-addresses`, `kitchen-moves`, and `account-deletion` were not re-run after these guards. Nothing was committed.

## 29 November 2026 — Meal plans slice 4: subscribe and pay

`POST /meal-plans/:id/quote` and `POST /meal-plans/:id/subscribe` are mounted. Subscribe writes one bill `Order` (`subscription_pack`, `accepted`, `upi`, `direct_upi`), one `Subscription`, and the `SubscriptionDrop` rows in one transaction. `ADVANCE` stays `pending_payment` until the seller confirms the bill. That confirm sets the bill to `completed` in the same write and then activates the pack. `PAY_AFTER` creates the pack as `active` with an unpaid bill only when the seller's `planPayTiming` is `ALLOW_PAY_AFTER`, the buyer has an `ended` pack with that seller whose bill is `seller_confirmed`, and the buyer has no uncancelled unpaid pack bill with that seller. A second open pack on the same plan returns 409 `ALREADY_SUBSCRIBED`.

Buyer order lists, the unscoped seller order list, and seller kitchen scopes omit `subscription_pack`. `GET /orders/:id` still returns the bill. `PATCH /orders/:id/status`, reject, and ready-by throw 400 `SUBSCRIPTION_BILL`. `POST /reviews` rejects a pack bill. Seller confirm notifies the buyer `subscription_activated`. Subscribe notifies the seller `subscription_started`. Both go through `notifyAsync` and cannot fail the request.

Skip, pause, undo, cancel, holiday, statement, reconcile, and `GET /subscriptions` are not mounted. `npm run test:unit` passed, every suite. On 29 November 2026, `node scripts/run-tests.js subscription-journeys` passed on UAT, including steps 5 to 7, 13, and 15. The full regression suite was not run. The API error handler now returns product codes that start with P, such as `PAY_AFTER_NOT_ALLOWED`, and still hides Prisma codes such as `P2002`. The subscribe transaction allows 20 seconds because the UAT pooler exceeded the 5 second default. Nothing was committed.

## 29 November 2026 — Meal plans migration applied on UAT

`npx prisma migrate deploy` applied only `20261127120000_meal_plans` on UAT host `aws-1-ap-southeast-2.pooler.supabase.com` (direct port 5432). `prisma migrate status` had shown that file as the only pending migration. The production env copy points at `aws-1-ap-south-1.pooler.supabase.com` and was not migrated. `npm start` was not run.

`npm run test:regression` from `societybites-backend` finished with failures. `subscription-journeys` passed (plan create, browse, cart guard, carrier guard). These also passed: `notifications-payload`, `whatsapp-cloud`, `whatsapp-settings`, `payment-provider`, `console-admins`, `coupons`, `coupon_recon`, `buyer-order-visibility`, `listing-catalog`, `buyer-purchase-history`, `kitchen-moves`, `test-otp`, `app-force-update`.

These failed: `regression-whatsapp-orders`, `regression-order-journeys`, `preorder-deep-link-auth`, `order-lifecycle`, `order-cancellation`, `order-reconciliation`, `order-messages`, `order-idempotency`, `seller-payment-preference`, `delayed-delivery-charge`, `account-deletion`, `seller-order-history`, `society-scoping`, `cross-society-order`, `preorder`. Most order and campaign creates returned 500. `delayed-delivery-charge` and `cross-society-order` included Prisma `P2028`. `account-deletion` failed inside a transaction with "Transaction not found". `society-scoping` failed because society `brigade-gateway` is not in this database. This run did not compare those failures with an earlier UAT run.

## 29 November 2026 — Meal plans slice 3: plan routes and carrier guards

`routes/mealPlans.js` is mounted at `/meal-plans`. A seller can create, edit, pause, close, and list plans. A same-society buyer can browse open plans when `subscriptions_mode` allows that seller. Create writes a carrier `Listing` with `catalogType` `PLAN` and `status` `inactive`, plus a `MealPlan`. The plan JSON does not include `listingId`. `sellerKitchenName` is the seller name, because listing JSON has no separate kitchen name. `POST /orders` returns 400 `PLAN_NOT_ORDERABLE` for that carrier before kitchen and FSSAI checks. Non-GET `/listings/:id` routes return 400 `PLAN_CARRIER`. `catalogType=all` on the seller's own list is `REGULAR` and `PREORDER` only. `GET /orders/seller/stats` omits pack orders from revenue and counts, and omits `PLAN` rows from listing counts. `pendingPaymentConfirmations` is unchanged. Admin listing list, admin search, society listing counts, and the admin city dashboard listing counts also skip `PLAN` unless the admin listings query asks for a catalog type. `lib/consoleAdmin.js` still counts every listing, because that count only decides whether a legacy admin account looks like a kitchen. Quote, subscribe, holiday, bill hiding, and order-status guards are not in this slice. `npx prisma migrate deploy` applied `20261127120000_meal_plans` on UAT (`aws-1-ap-southeast-2.pooler.supabase.com`, port 5432). It was the only pending migration. The production copy host `aws-1-ap-south-1.pooler.supabase.com` was not used. `npm start` was not run. `npm run test:regression` then passed `subscription-journeys` (steps 1 to 4). Fifteen other regression suites failed; see the handover entry above this one. Nothing was committed.

## 29 November 2026 — Meal plans slice 1: schema and settings

`MealPlan`, `Subscription` (including `reconciledAt`), and `SubscriptionDrop` are in `schema.prisma`. `User.planPayTiming` defaults to `ADVANCE_ONLY`. `PATCH /auth/me/profile` accepts it for sellers and super admins only. `GET /auth/me` includes it. `lib/subscriptions/subscriptionSetting.js` reads `subscriptions_mode` (`off` when missing or invalid) and `subscriptions_allowlist` (seller phone only). `GET/PATCH /admin/settings` return and write those fields and keep the existing audit log. Migration `prisma/migrations/20261127120000_meal_plans/migration.sql` is hand-written and was not applied. `npx prisma validate` reported the schema valid. `npx prisma generate` wrote Prisma Client 5.22.0. No other Prisma command was run. `npm run test:unit` passed, including `subscription-setting`. Slice 2 files were not edited. No meal-plan route is mounted. The admin Flutter card is still slice 7.

## 29 November 2026 — Meal plans slice 2: pure schedule and ledger

`lib/subscriptions/istTime.js`, `schedule.js`, and `ledger.js` are in source. They are pure functions: IST dates, pack drop dates, cutoff classification, and the pack statement. Unit tests `subscription-schedule` and `subscription-ledger` cover worked examples A and B. No route calls them yet. No database command was run for this slice. Schema, admin kill switch, and `planPayTiming` from slice 1 were not in the working tree when this was written.

## 29 November 2026 — Meal plans design: move/delete guards and payment screen copy

Still **design only**, no code, nothing committed. Two more v1 requirements were added to [SUBSCRIPTION_MEAL_PLANS_DESIGN.md](SUBSCRIPTION_MEAL_PLANS_DESIGN.md). (1) **D20, section 9.7:** buyer place switch (`selectBuyerAddress`), kitchen move request and approval, and account deletion are blocked with 409 `OPEN_SUBSCRIPTIONS` while a pack is `pending_payment` or `active`. Pause does not unblock. Approving a kitchen move also moves `MealPlan.societyId`, and deleting a seller closes their plans. (2) **D21, section 12.9:** `PaymentScreen` gets pack copy. The guards ship in slice 5 with cancel. The payment copy ships in slice 8. Checked in source today: `POST /societies/join` refuses users who already have a society, and `PATCH /auth/me/profile` never writes society or flat, so `selectBuyerAddress` is the only buyer move path.

## 29 November 2026 — Meal plans design: cron, pack insights, pay-after locked in

Owner confirmed three additions stay in v1 of the meal-plans design (still **design only**, no code): (1) in-process reconcile **cron** via `setInterval` in the API (`subscriptionReconcileJob.js`, section 7.15), (2) **pack revenue** on existing seller insights (`mealPlans` block, section 10.5), (3) **pay-after** remains as designed (D5 / D18 / section 7.16). Decisions D14/D18/D19 updated in [SUBSCRIPTION_MEAL_PLANS_DESIGN.md](SUBSCRIPTION_MEAL_PLANS_DESIGN.md). Owner has a UAT database (prod data copy) for migrate/test; do not migrate production without the owner. **No application code, nothing committed.**

## 27 November 2026 — Meal plans (subscriptions) design written, no code

Owner worked through a food subscription model and asked for a design an implementer can follow. It is in [SUBSCRIPTION_MEAL_PLANS_DESIGN.md](SUBSCRIPTION_MEAL_PLANS_DESIGN.md): data model, rules in IST, API, notifications, Flutter screens, tests, and a build-order slice list. A plan is a carrier `Listing` with `catalogType = "PLAN"` plus a `MealPlan`; the pack bill is an `Order` of `type = "subscription_pack"`. Off by default behind `subscriptions_mode`. **No application code, no migration, nothing committed.** Next: owner decides when to hand it to the implementer. The implementer must not apply the migration to the live database without the owner. The checked integration points (order create guard, seller and buyer order lists, payment confirm hook, reviews guard, listing feed leaks) are listed in section 4 and section 9 of that page.

## 26 November 2026 — Partner search auto-retry once

If a partner task stays UnFulfilled / finding a rider for 15 minutes (from `DeliveryTask.bookedAt`), the API cancels that Prorouting booking and `createasync` once. The card shows **Trying another rider**, then **Finding a rider**. `Order.status` stays `ready`. After 60 minutes still hunting, cancel partner, `seller_fallback`, seller can Complete. Override minutes with `PARTNER_SEARCH_RETRY_MINUTES` and `PARTNER_SEARCH_FALLBACK_MINUTES`. Triggered on order GET/list live-status (and webhook). Apply migration `20261126120000_partner_search_retry`. Not committed.

## 26 November 2026 — Cart hides actuals line for partner

Checkout no longer shows Delivery charge “Confirmed when ready” when this buyer+listing is partner-eligible (toggle, allowlist, UPI, cross-society seller delivery). The quote still appears after place-order on payment. Cash and non-allowlisted carts keep today’s actuals line. Not committed.

## 26 November 2026 — Partner trip steps on kitchen and orders

The partner card for buyers and sellers shows Rider → Pickup → En route → Nearby → Done from `DeliveryTask.state`. Headline copy matches the current Prorouting step (on the way, at delivery, delivered). Failed or cancelled trips hide the track. Not committed.

## 26 November 2026 — Partner delivered completes the order

Prorouting `Order-delivered` (webhook or list/GET live `/status`) sets `Order.status` to `completed` when the order is `ready` or legacy `picked_up` and `assertCanCompleteOrder` passes. No new order status. Kitchen Complete is hidden while the rider is in flight; it remains a fallback if the partner trip fails, is cancelled, or RTO. FCM/WhatsApp on that complete still cannot fail the webhook. Not committed.

## 25 November 2026 — Partner LSP name and live status on order GET

Opening `GET /orders/:id` re-reads Prorouting `/status` for in-flight partner tasks and stores LSP name, rider, and `tracking_url`. The Flutter card shows the LSP even before a rider name, and **Track rider** when that URL exists. Not committed.

## 25 November 2026 — Partner delivery quote on seller UPI

Eligible seller-delivery UPI orders now call Prorouting `/partner/estimate` before lock. The payment screen shows Food and Partner delivery separately; the UPI amount is the clubbed total to the seller. Estimate failure skips lock (today’s path). Toggle off / empty allowlist / pickup / cash / pre-order still never estimate. Ready books with `estimated_price` when the estimate id is still stored, else `fastest_agent`. Not committed.

## 25 November 2026 — Partner delivery migration applied

`npx prisma migrate deploy` applied `20261125140000_partner_delivery_task` on the database in local `.env` (live Supabase). `Order.deliveryProvider` is nullable; `DeliveryTask` is empty. AppSetting toggle still defaults off. Code is not checked in; production DigitalOcean still runs the old API. A Render UAT API was deferred. Not committed.

## 25 November 2026 — Prorouting Postman collection checked

Public doc: https://documenter.getpostman.com/view/30345080/2sA3Qv8B13 (collection `Prorouting Logistics Gateway API`). Header is `x-pro-api-key`. Preprod host in the intro is `https://preprod.logistics-buyer.prorouting.in`. Status callbacks use `order.tracking_url` (not only `url`). LSP cancel can send `UnFulfilled` again before pickup; that is now applied instead of dropped as stale. JSON `status: 0` is treated as failure. Estimate, issue tickets, and track-location callbacks are in their suite and not used in this POC. Not committed.

## 25 November 2026 — Prorouting confirmed createasync workflow

Vendor instruction matches the POC: book with `createasync` only when food is ready, handle the status callback, cancel if the SocietyEats order is no longer needed, and use `/track` only if live location is needed. Happy path states: UnFulfilled → Agent-assigned → At-pickup → Order-picked-up → At-delivery → Order-delivered. The API key belongs only in local `.env` as `PROROUTING_API_KEY` (gitignored). Do not put it in source or docs. They did not send a base URL or webhook token in that note; preprod host stays the documented default until they confirm otherwise. Not committed.

## 25 November 2026 — Partner delivery Flutter + OTP split

Order JSON `delivery` now hides pickup OTP from the buyer and drop OTP from the seller. Ready attaches the latest `DeliveryTask` onto the status patch. The app shows a partner card on the fulfilment banner, skips the actuals-charge dialog for partner orders, and the admin dashboard has the Prorouting switch plus an allowlist editor. Migration still not applied. Not committed.

## 25 November 2026 — Prorouting POC first backend slice

Kill switch and empty allowlist are in code. `lib/delivery/` plus webhook, admin settings, and order create/Ready/cancel hooks. Unit tests `delivery-prorouting.test.js`. Additive migration `20261125140000_partner_delivery_task` is in the repo but was **not applied** from this session. `npm start` would migrate; use `npm run dev` or `SKIP_DB_MIGRATE=true` until you want that. Toggle still defaults off. No Flutter UI yet. Not committed.

## 25 November 2026 — Prorouting partner delivery design (no code)

Owner chose Prorouting for a delivery POC and rejected uEngage for this pass because of the onboarding fee. Kill switch: `delivery_provider` missing or `seller` means today’s seller-delivery path, including after a future deploy. `prorouting` plus a **non-empty** phone allowlist is required before any booking; an empty allowlist still books nobody. Food stays direct UPI. Platform wallet pays the rider. No new order statuses. Fare is not folded into `Order.total` in the POC. Full write-up: [PARTNER_DELIVERY_POC.md](PARTNER_DELIVERY_POC.md). **No application code, no migration, not committed.** Next: owner must ask for implementation.

## 24 November 2026 — Phase-1 regression failures

The 23 November push failed the Flutter job on two tests. The address test now includes a login token, because a saved profile without a token no longer loads places. The home test expects "Closest first · up to 15 km", which is the Beyond your society subtitle for that city's reach. `whatsapp-settings` and `payment-provider` read Postgres, so they are regression suites. The unit job has no database and was failing on `DATABASE_URL`. Not committed.

## 23 November 2026 — A missing login token does not show the server sentence

Profile still shows the saved name and society when the web login token is gone. The address list no longer calls the server in that case, and it no longer prints "Missing or invalid Authorization header". It keeps the place already on screen and offers "Sign in to manage addresses". Other screens that use `userFacingError` say "Please sign in again to continue." Not committed.

## 23 November 2026 — Web like needs a stored login token

Liking a dish calls `POST /listings/:id/like` with the bearer token. The button used to treat a saved user id as signed in, then send the request with no Authorization header. The server answered "Missing or invalid Authorization header". On web, the access token and refresh token are now also kept in browser preferences, because secure storage was empty after a reload while the user id remained. If neither token is available, the heart asks the buyer to sign in instead of showing that server error. Not committed.

## 23 November 2026 — Web Nearby kitchens follows the Up to chip

The dish count and category chips already used the selected distance. Web Nearby kitchens was still built from the feed before that filter, so "0 dishes within 1 km" could sit above cards at 3 km and 6 km. That section now uses the same distance list as the count, which the phone home already did. The section subtitle uses the selected distance. Own-society dishes stay visible at any chip. Not committed.

## 23 November 2026 — UPI type removed from the app

Seller Settings, first-time setup, the UPI edit sheet, and the admin order screen no longer ask or show Personal vs Merchant UPI. Checkout still uses the UPI ID and display name. QR, copying the ID, and opening a UPI app are unchanged. `User.upiAccountType` stays in the database with default `PERSONAL`. The server still stores the value when an older app sends it, so the build already in review does not fail on save. The current app does not send the field. No migration. Not committed.

## 20 November 2026 — Discovery home

State 1 is one screen with two layouts. Both stay Discovery, and nearby dishes do not change the marketplace state. With no eligible nearby dishes, the screen shows the hero, six inspiration categories, and the community section. When eligible nearby dishes are already in the loaded feed, web and mobile keep the existing home so those dishes can be ordered there. Discovery is only the screen for a society with nothing nearby. Its hero says no kitchens are selling in the society or within the city's configured reach. The chef button says First until a dish from that society is in the loaded feed. A failed or ineligible nearby load hides the section. There is no share flow, so Invite neighbours is not shown. Become a seller uses the existing start-selling callback. The cook card stays for a new signup and for a seller who has not listed a product. It is hidden only when that signed-in seller already has a listing. A previous seller flag on the device does not hide it. After login, every home state ends with the community chef hunt card. All Items shows 5 dishes at random, and See all opens the rest. Home asks whether a seller already has a listing only after the society feed has painted, and reuses that answer until the kitchen changes. First-screen photos are the ones warmed. The phone home builds each discovery section as its own sliver, so sections below the fold wait. Its button opens the resident's WhatsApp with a prefilled note, https://www.societyeats.com, and the Android Play Store link. Guests do not see that card. The search row did nothing, so it is not shown. Categories do not filter the catalogue. A society that already has listings keeps the existing home. The Growing placeholder is no longer shown. State 3 is still the existing home screen. Zooming across the wide-web width used to drop the Discovery cover and show the existing web home; the cover now stays with the shell. Not committed.

## 20 November 2026 — Adaptive home framework

`MainShellScreen` now opens `AdaptiveHome`, which keeps `HomeScreen` and covers it only for Discovery or Growing. Active, at least 5 sellers and 20 available listings, returns `HomeScreen` by itself. Thresholds live in `MarketplaceHomeThresholds.standard`. Counts use the listings Home already loaded: active, not pre-order, not FSSAI-blocked, inside the default distance. Search and the distance chip do not change the state. A failed load stays on `HomeScreen`. `flutter test test/marketplace_home_state_test.dart` passed, 8 tests. Existing home feed tests passed in the same session. No backend, API, database, or config file was changed. This is not committed.

Written 15 November 2026 after a documentation pass. Facts below were checked with Git and by reading source. Assumptions are marked.

## Current project state

SocietyEats is a working hyperlocal marketplace, not a blank MVP. Buyers order from society kitchens. Sellers publish listings, choose pickup or delivery and a radius, and confirm direct UPI or cash. Admins operate an in-app console. Optional WhatsApp and Cashfree exist and default off or to direct UPI.

The product name in the UI is SocietyEats. The repo, package, and backend folder are still SocietyBites.

## Git

| Item | Value |
|---|---|
| Remote | `https://github.com/agrawalpuran/societybites.git` |
| Branch | `main`, tracking `origin/main` |
| HEAD | `2d6871cbe957c01b5c1def46b12bb2733a99b9a3` |
| HEAD subject | `Enhancement 14-Nov` |
| HEAD date | 14 November 2026, 16:56 +0530 |
| Author | Puranmal Agrawal |
| Stashes | None (`git stash list` was empty) |
| Other local branches | `backup-before-github-merge`, `rename-to-societyeats` |

This handover did not fetch from origin. "Tracking origin/main" was true at the start of the documentation session. A newer remote commit may exist if someone pushed later.

## Admin city work included with the knowledge base

On 15 November 2026 the admin city filter, the per-city platform fee, and this knowledge base were committed together, on top of `2d6871c` (`Enhancement 14-Nov`). The behavior below is the source of truth for that commit. A browser pass of the admin chips was still open when the commit was made. The two unit tests had already printed OK.

### What this commit adds

Admins can pin the console to one active serving city. The choice is stored on the device under the preferences key `admin_city_scope_key`. An empty choice means all cities. A saved city that is no longer an active serving city is cleared.

The chip bar is on these shell tabs: Dashboard, Societies, Listings, Orders, Performance, Reviews, Issues, and Coupons. It is not on FSSAI, Address proof, Kitchen moves, Audit log, Users, or Console access. Switching the chip reloads the list on that tab. A line above the chips says the tab is filtered to the selected city.

`?cityKey=` is optional. Missing, empty, or `all` means no city filter. Any other value must be an active serving-city key, lowercased. Otherwise the API returns 400 with code `INVALID_CITY_KEY`. Societies are grouped by `canonicalCityKey`, so `Bangalore` and `Bengaluru` count as `bengaluru`. A city with no societies is queried as an empty set, not as every society.

These GETs accept `cityKey`: `/admin/dashboard`, `/admin/growth`, `/admin/growth/members`, `/admin/societies`, `/admin/listings`, `/admin/orders`, `/admin/reviews`, `/admin/issues`, `/admin/coupons`, `/admin/settings`, and the performance routes that pass `req.query` into `adminSellerPerformance.js` (`/admin/performance/summary`, `/sellers`, `/sellers/:sellerId`, `/sellers/:sellerId/orders`, `/campaigns`, `/export`).

`GET /admin/dashboard/cities` is new. It returns `activeCities`, one `rows` entry per active city (societies, sellers, 7-day orders, 7-day food GMV), `totals`, and `periodDays` (7). The dashboard table can select a city from a row.

Coupon list filtering keeps coupons with no eligible societies, plus coupons whose eligible societies intersect the city. Issues are filtered by the reporter's current society. Reviews are filtered by the order's society.

Platform fee can now differ by city without a Prisma migration. `AppSetting.platform_fee` stays the global fee. `AppSetting.city_platform_fees` is a JSON object of city key to amount. `POST /orders` calls `resolvePlatformFee({ societyId })`, which uses the society's city override when one exists and otherwise the global fee. A signed-in buyer reads that amount from `GET /settings/platform-fee`. `GET /settings` still returns the global fee for force-update and serving-city data.

`PATCH /admin/settings` with `?cityKey=` and `{ "platformFee": number }` writes that city's override. The same patch without `cityKey` still updates the global fee. `{ "useGlobalPlatformFee": true }` with `?cityKey=` deletes that city's override. The dashboard fee card shows the city amount, says when it is still using the global fee, and can switch back to global. Negative values are rejected. Amounts are rounded to two decimals.

`npm test` in `package.json` now includes `tests/admin-city-dashboard.test.js` and `tests/platform-fee-city.test.js`. Both were run on 15 November 2026 and printed OK. They do not hit the database. The admin screens were not clicked through in a browser for this review.

`pubspec.yaml` in this commit moves the app version from `1.0.0+57` to `1.0.0+58`. That bump is not required by the city logic.

Saving active serving cities clears the in-memory society-to-city map in `adminCityDashboard.js`.

Files that implement the feature:

- `lib/screens/admin/admin_coupons_screen.dart`
- `lib/screens/admin/admin_dashboard_screen.dart`
- `lib/screens/admin/admin_issues_screen.dart`
- `lib/screens/admin/admin_listings_screen.dart`
- `lib/screens/admin/admin_orders_screen.dart`
- `lib/screens/admin/admin_reviews_screen.dart`
- `lib/screens/admin/admin_seller_performance_screen.dart`
- `lib/screens/admin/admin_shell_screen.dart`
- `lib/screens/admin/admin_societies_screen.dart`
- `lib/services/api_service.dart`
- `lib/services/session_service.dart`
- `lib/widgets/admin_growth_panel.dart`
- `lib/widgets/admin_city_scope_bar.dart`
- `lib/widgets/admin_dashboard_cities_table.dart`
- `lib/admin/`
- `pubspec.yaml`
- `societybites-backend/lib/adminGrowth.js`
- `societybites-backend/lib/adminSellerPerformance.js`
- `societybites-backend/lib/adminCityDashboard.js`
- `societybites-backend/lib/coupons.js`
- `societybites-backend/lib/issueReports.js`
- `societybites-backend/lib/platformFee.js`
- `societybites-backend/lib/servingCities.js`
- `societybites-backend/package.json`
- `societybites-backend/routes/admin.js`
- `societybites-backend/routes/orders.js`
- `societybites-backend/routes/settings.js`
- `societybites-backend/tests/admin-city-dashboard.test.js`
- `societybites-backend/tests/platform-fee-city.test.js`

`GET /admin/dashboard/cities` and `GET /settings/platform-fee` arrived in this commit. They were not in `2d6871c`.

The knowledge-base files (`AGENTS.md`, `docs/PROJECT_CONTEXT.md`, and the other new docs) describe the product. Application logic was not rewritten to match the docs.

## Last completed committed work

Commit `2d6871c` (`Enhancement 14-Nov`) is the parent of the city-scope and knowledge-base commit. Its message does not describe its own diff. Before that commit, the product already included kitchen moves, buyer addresses, coupons, Cashfree scaffolding, storefront slugs, FSSAI, and the admin console.

## Current development focus

The admin city filter and per-city platform fee are in the repository. The next check is the admin UI in the browser: city chips, the city comparison table, and the fee card. Do not start a different feature until that pass is done.

## Pending tasks

1. Click through the admin city chips and the dashboard fee card. The unit tests passed before the commit. The browser flow had not been confirmed.
2. Confirm production API host (DigitalOcean URL in the client versus Render comments in `.env.example`).
3. Rotate and untrack the APNs private key. See [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

## Known blockers

No code blocker was proven for the city-scope work. These items are unverified external facts, not current build failures:

- Meta WhatsApp approval. Historical. Not re-checked.
- Cashfree account and Easy Split. Needed only if that provider is enabled.
- Wildcard `*.societyeats.com`. Not in `vercel.json`.

## Important files to inspect next

- `societybites-backend/lib/adminCityDashboard.js`
- `societybites-backend/routes/admin.js`
- `societybites-backend/tests/admin-city-dashboard.test.js`
- `lib/admin/admin_city_scope.dart`
- `lib/screens/admin/admin_shell_screen.dart`
- `lib/screens/admin/admin_dashboard_screen.dart`
- `lib/services/api_service.dart`

## Recommended next step

Exercise the admin city chips and the city platform-fee card in the browser. The two unit tests already passed on 15 November 2026.

## Assumptions

- Origin was level with `2d6871c` when status was read. Not re-fetched later.
- The `pubspec.yaml` diff is only the version bump `1.0.0+57` to `1.0.0+58`.
- No second developer is editing the same files. Only this working tree was inspected.
