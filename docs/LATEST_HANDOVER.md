# Latest handover

## 11 December 2026 — Support email on the site

`support.societyeats@gmail.com` is tappable in the website footer Support column and at the bottom of the empty-society phone page. Tapping it opens mail. `flutter test test/download_app_band_test.dart test/marketplace_home_state_test.dart --name "support|store badges|footer"` passed. Not committed.

## 11 December 2026 — Store badges on the phone website

The empty-society page on the website ends with the App Store and Google Play badges, under "Download the app". There is no QR on that page. The installed iPhone and Android apps do not show the badges. The wide-site footer band is unchanged. `flutter test test/marketplace_home_state_test.dart --name "store badges"` passed. The live site still shows the old page until the next web deploy. Not committed.

## 11 December 2026 — WhatsApp notice on first setup

New members see one small line at the bottom of the Order food / Sell food screen: continuing agrees to the Terms and Privacy Policy, and order updates may arrive by WhatsApp and app notification. Terms and Privacy in that line open the existing legal pages. Returning members do not see that screen. The Privacy Policy and Terms now name WhatsApp for the phone number on the account. Last updated is 11 December 2026. Seller Terms are unchanged. Not committed.

## 11 December 2026 — About page

Profile → About Us and the website footer Support link open the same page: homemade, hyperlocal, hygiene, trust, and what buyers and cooks get. The app version stays at the bottom of that page. Payment is not mentioned. `flutter test test/about_screen_test.dart` passed. The open Chrome session was not reloaded. Not committed.

## 10 December 2026 — Download the app on the website

The web marketplace footer leads with a Download the app card: App Store and Google Play badges, and on a wide screen one QR. The QR encodes `https://www.societyeats.com/get`. `vercel.json` sends an iPhone or iPad user agent to `https://apps.apple.com/in/app/societybites/id6807229918` and an Android user agent to the Play listing `com.puran.societybites`. Any other visit to `/get` stays on the site. The chef-hunt WhatsApp text now includes that same iPhone link. The redirect is not live until the next Vercel deploy. `flutter test test/download_app_band_test.dart` passed (4 tests). The open Chrome session was not reloaded. Not committed.

## 10 December 2026 — Neighbors said on Home

Home (phone and web) can show a “Neighbors said” strip from existing food reviews. `GET /reviews/neighbors` is public with optional JWT; a signed-in user’s society city wins over query params. Cards are 4–5★ comments with first name and society only (no dish, cook, time). The strip hides when there is no eligible comment. Web and phone use a slow horizontal quote marquee (pause on press/hover; off when the device asks for less motion). The city snapshot card is gone. Pause on press/hover; no motion when the device asks. A failed fetch does not fail Home. Kitchen sites do not show it. Home starts `GET /reviews/neighbors` with the listings load instead of after it. The quotes query filters reviewer society city in SQL and no longer loads every society. Local / non-production pads the strip with four sample comments (Ananya, Rahul, Meera, Kavya) so Home is not empty. Production (`NODE_ENV=production`) does not pad unless `DEMO_NEIGHBOR_QUOTES=true`. Set `DEMO_NEIGHBOR_QUOTES=false` to turn padding off locally. No Prisma change. Not committed.

## 7 December 2026 — Serving cities not full-bleed on web

Admin Serving cities uses the same `centerOnWeb` 720px column as Payout account. Phone layout is unchanged. Not committed.

## 7 December 2026 — Payout account not full-bleed on web

Seller Payout account uses the same `centerOnWeb` 720px column as seller settings, so PAN, UPI/Bank, and Save no longer stretch across a wide desktop. Phone layout is unchanged. Not committed.

## 7 December 2026 — Login legal links on one row

Login footer Terms of Service, Privacy Policy, and Help Center sit on one line (with dots). They were stacking because each `Align` filled the width. There is no seller subscription toggle in the product; monetization in admin is Platform fee. Not committed.

## 7 December 2026 — Partner delivery per serving city

Admin Partner delivery no longer uses one global switch or the top city chip. The card opens a list of serving cities; each has On/Off. WhatsApp and payments stay app-wide. The phone allowlist stays one global list (empty still books nobody). Backend: `AppSetting.delivery_provider_cities` JSON; a city with no row inherits `delivery_provider` so a live global POC does not turn off. Pickup and drop must be the same city. `PATCH /admin/settings` with `deliveryProvider` only still writes the global key. `deliveryCityKey` plus `deliveryProvider` writes a city override. No Prisma migration. In-flight `Order.deliveryProvider = prorouting` is unchanged. Not committed.

## 5 December 2026 — preorder pickup order used cash on a UPI-only seller

`preorder` created the seller-delivery UPI order, then failed `POST /orders` pickup with cash: `400 This seller accepts UPI only`. The seed seller on this UAT database is UPI-only. The pickup case is about `fulfilmentMethod: pickup` and `deliveryCharge === 0`, so it now pays with UPI. Did not change the seller’s live preference. Not committed.

## 5 December 2026 — society-scoping no longer requires Brigade Gateway seed

`society-scoping` failed because UAT has no society id `brigade-gateway`. The suite still needs the seed buyer (`+919845154070` with a society). It now creates a throwaway other society and seller for the run (and deletes them after). Listing detail 404 is checked as that other seller’s dish, because an owner can always `GET /listings/:id`. Did not run `prisma db seed` against UAT. Not committed.

## 5 December 2026 — Account delete 500 (closed transaction)

`account-deletion` failed on `DELETE /auth/me` at `tx.preOrderCampaign.updateMany`. Prisma reported a closed interactive transaction (`Transaction not found` / expired 5s default) after several sequential writes on remote UAT. `deleteAuthenticatedAccount` now uses a 15s timeout, same idea as campaign create. Writes stay in one transaction. Not committed.

## 4 December 2026 — Pre-order campaign create 500 (P2028)

`preorder-deep-link-auth` failed on `POST /preorder-campaigns` with a generic 500. The real Prisma error was `P2028`: the interactive transaction closed after the default 5s because create + listing inserts + nested `findUnique` (seller/society/flat/reviews) ran against a remote UAT database. Writes stay in the transaction; the nested read runs after commit. Timeout is 15s as a backstop. The test mini-app now logs `error.code` on 500s. Re-run `node tests/preorder-deep-link-auth.test.js` from `societybites-backend`. Not committed.

## 4 December 2026 — Dead session, WhatsApp webhook, SocietyEats copy

Uncommitted pass on `main`. Did not commit or push. Did not run `npm run test:regression`. Did not open `.env`.

Startup: when SharedPreferences looks onboarded, `resolveAuthStartScreen` reuses `warmAuthCache`. If both JWT and refresh token are confirmed missing, the local session is cleared and Login opens (web still uses the marketplace). A secure-storage read error does not sign the user out. `ApiService._send` now invalidates once when an auth-required endpoint returns 401 with no `Authorization` header. Guest/public paths are unchanged. Home recovery keys `home-error-sign-in`, `home-error-retry`, and `home-error-start-fresh` are unchanged.

WhatsApp: `GET/POST /webhooks/whatsapp` (Meta verify token and `X-Hub-Signature-256`). Handler returns 200 then logs statuses. No schema change. `whatsappCloud.js` retries `ECONNRESET` / `ETIMEDOUT` / `ENOTFOUND` once with the existing 600 ms backoff, does not retry Meta 4xx (`#132001`, `#132000`, `#131042`), and distinguishes `invalid_phone` from `no_phone`. Boot logs set/missing for template names, language, phone number id, and token presence, and warns if ready/completed templates are unset. Failures still cannot fail an order.

User-visible "SocietyBites" copy on named screens, notifications, marketing/support pages, and `launchCity.js` is now SocietyEats. Technical identifiers were not renamed. Login footer Terms, Privacy, and Help now open the existing legal/help screens.

## 3 December 2026 — WhatsApp failure logs say why

Two local test orders reached no seller on WhatsApp. SE-092954 logged only `new_order: fetch failed`, and SE-467293 logged `(#132001) Template name does not exist in the translation`. The log did not say which template or language was sent, or why the network call failed. `lib/whatsappCloud.js` now adds a `data` object to the `whatsapp` error log and to the retry warning: `orderNumber`, `template`, `language`, `statusCode`, Meta `metaCode`, `metaSubcode`, `fbtraceId`, and for network failures `causeCode` and `causeMessage` (for example `ENOTFOUND`, `ETIMEDOUT`, or a certificate error from `err.cause`). It never logs the token or a phone number. The log message text is unchanged, retry rules are unchanged, and a failed send is still swallowed. Test added in `tests/whatsapp-cloud.test.js`; `node tests/whatsapp-cloud.test.js` passes. Separate finding, not a code change: the local `.env` repeated `WHATSAPP_TEMPLATE_NAME` three times, so the last value (the ready template) was used for the seller new-order message. The ready and completed templates belong in `WHATSAPP_TEMPLATE_READY` and `WHATSAPP_TEMPLATE_COMPLETED`. I did not edit `.env`, and I have not seen a live send succeed after that fix. Not committed.

## 3 December 2026 — Stuck Home after an Android reinstall

A buyer reinstalled from Play, signed in, and Home showed "Live data unavailable" with Retry that never worked. Logging out fixed it. Likely cause, from code and not reproduced on a device: Android Auto Backup restored SharedPreferences (`user_id`, `society_id`) but not the Keystore-held tokens. Startup trusts those ids and opens Home, `GET /listings` goes out with no `Authorization` header, and the 401 never triggers the refresh/log-out path, so Retry repeats the same call. Two changes: `android:allowBackup="false"` in `AndroidManifest.xml` so a reinstall starts clean (needs a new Play build), and the Home error card in `home_screen.dart` now splits by cause. A sign-in failure shows **Sign in again** (clears the session and uses `ApiService.onSessionInvalidated` to open Login) and no Retry. Any other failure keeps **Retry**, and after three failed loads in a row adds **Sign out and start fresh** with a confirm dialog. The card title is now "Couldn't load kitchens". Web Home (`WebMarketplaceHome`) is unchanged. Not done: a startup check that onboarded-but-no-token goes to signed-out, and a 401-with-no-token path in `ApiService._send`. Phones already in this state still need the card button until those ship. Tests added in `test/regression/dead_session_home_test.dart` and pass. `test/listing_availability_ux_test.dart` "Veg toggle…" fails on a missing `kitchen-photo-dry-fruit` key; this change does not touch it, and I did not check it against a clean tree. Not committed.

## 30 November 2026 — Kitchen cards on Home

Phone and wide-browser Home group the dishes already loaded into one card per kitchen. The card swipes through that kitchen's photos, and advances every 4 seconds unless a finger is down or the device asks for less motion. Each dish has its own dot under the photo. A kitchen with one dish keeps that same dot space, so cards in a row are the same height. The photo fills a 4:3 frame without stretching. A dish with no photo still shows its placeholder. Top resident kitchens, Nearby kitchens, and Further out sit on one compact row. A right arrow shows when more kitchens sit off-screen, and a left arrow shows after the row has moved. Seller rows still use a three-dot window. The dish name on the photo opens that dish. The kitchen name opens the storefront. Pre-orders, cart, orders, and a kitchen's own public page stay dish cards with Add. All Items previews 5 kitchens. Nothing was committed.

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
