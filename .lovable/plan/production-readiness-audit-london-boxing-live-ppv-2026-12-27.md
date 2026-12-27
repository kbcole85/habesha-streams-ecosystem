# Production readiness audit: London boxing live PPV

Verdict: NOT READY. Nothing was edited, deployed, charged or changed. Evidence tags: [R] = runtime check run today (27 Dec 2026), [C] = code/schema file inspection only.

Limits of this audit: the backend is paused, so live database rows, live access rules, sign-in settings, stored secrets on the backend, function logs and any end-to-end flow could not be tested. Schema findings come from the saved migration files, not the live database.

## Blockers (each one alone stops the event)

1. Backend is paused. [R] Cloud status reports paused; backend address does not resolve; database queries rejected; no logs in the last 30 days. Sign-in, checkout, entitlement and playback are all down.
2. App is not published. [R] Published address returns 404; `habesha-streams.com` (hardcoded fallback in 3 payment functions) has no DNS record.
3. Stripe never tells this app about payments. [R] Stripe has 2 live webhook endpoints and both point to a different Lovable project; none targets this app's `stripe-webhook`. A buyer would be charged and still see the paywall. `STRIPE_WEBHOOK_SECRET` exists by name but matches no endpoint for this app.
4. The live stream has no paywall. [C] `Live.tsx` and `mux-live-stream` action `get` return the playback address to any signed-in user; no purchase check exists anywhere on the live path. PPV checks exist only for uploaded videos (`get-signed-video-url`).
5. Live streams are created as public. [C] `playback_policy: ["public"]`; [R] all 25 most recent Mux streams are public. One shared link plays for everyone, with no expiry.
6. Broadcast key is readable by the public. [C] `live_streams` policy "Anyone can view active streams" exposes every column including `mux_stream_key` to signed-out visitors. Anyone could take over the broadcast.
7. Users can grant themselves access. [C] `subscriptions` allows users to insert/update their own row (a `test_code_` id unlocks everything, PPV included); `profiles` allows self-update of `is_subscribed`. No later migration removes these.
8. No way to buy a ticket for a live event. [C] The PPV button is tied to uploaded videos only; no page links to `/live/:id`; no live-event ticket record exists. On iPhone the PPV button is deliberately hidden.
9. Wrong merchant identity for a London event. [R] Stripe account is live, UK, default GBP, website `sapphirecars.co.uk`, card statement text `SAPPHIRECARS`; last 10 checkouts belong to another site. PPV price is USD 7.99 only, hardcoded. High dispute risk.

## Feature table

| Area | Status | Evidence |
|---|---|---|
| Stripe mode | PASS (live) | [R] key reads live price; charges and payouts enabled |
| Stripe prices | PARTIAL | [R] $4.99 monthly and $7.99 PPV active; app text says $5; `ppv_price` column unused [C] |
| Stripe webhook delivery | FAIL | Blocker 3 [R] |
| Webhook logic | FAIL | [C] event marked "seen" before processing, so a failed attempt is skipped forever on retry; no `payment_status` check (Klarna etc. are active [R]); refund events not handled; reads subscription date fields removed in the pinned Stripe API version (likely crash); user lookup lists only first page of users |
| Checkout creation | FAIL | [C] `create-ppv-payment` trusts price and video ids sent by the browser; no input validation |
| Other gateways | n/a | Only Stripe and RevenueCat (iPhone subscription) exist; no PayPal/Paddle |
| RevenueCat | UNVERIFIED | [C] shared-secret check present; subscription only, no PPV; app writes `is_subscribed` from the phone (same hole as 7) |
| Entitlement (uploaded video) | PARTIAL | [C] server check is sound in order Admin, Creator, Code, PPV, Subscription, but undermined by 7; no 48-hour window enforced though advertised |
| Entitlement (live) | FAIL | Blockers 4, 5 |
| Sign-in | UNVERIFIED | Backend paused. [C] email/password only; no password reset, no Google; memory notes email auto-confirm on and leaked-password check off |
| Roles/admin | FAIL | [C] any user can make themselves a creator and create Mux streams (cost, abuse); a user with both admin and creator roles is refused by `mux-live-stream`; admin device reset reads the request body twice so the target is lost; no admin refund, ticket grant or stream kill switch |
| Ingest | PARTIAL | [R] Mux credentials valid (list returned 200). [C] broadcasting works only from the iPhone app plugin; web "Go Live" shows a camera preview but sends nothing; no Android plugin; no OBS/encoder path shown to the operator; no backup ingest; every stream idle [R] |
| Playback | UNVERIFIED | [C] hls.js plus native HLS; fatal error shows "retrying" but never retries; 15s polling per viewer through a function |
| DRM | FAIL | [C] none. No Widevine/FairPlay; site text claims "DRM protected". Mux token cannot read signing keys [R] |
| Watermark | PARTIAL | [C] on uploaded videos only, removable overlay; none on live |
| Concurrency | FAIL | [C] device check runs once at sign-in, fails open on error, fingerprint stored in browser storage (clearable); nothing limits simultaneous live viewers per account |
| Geo restriction | FAIL | [C] UI text only; no enforcement found |
| Mobile | UNVERIFIED | [C] Capacitor iOS/Android projects present; no build or device test run; Android allows mixed content |
| Refunds | FAIL | [C] no refund handling anywhere; policy page mentions annual plans and purchases that do not exist |
| Email | FAIL | [C] no receipt, ticket or support email code; domain status not checked (backend paused) |
| Security scan | UNVERIFIED | Needs live backend; all 11 functions have built-in token check off and CORS `*`; several log user emails |
| Monitoring | FAIL | [C] no error tracking or alerting; [R] no logs available |
| Load | FAIL | [C] each viewer calls a backend function plus a Mux API call every 15s (Mux API rate limits); `encoding-worker` is open to anyone and randomly fails 10% of videos; no load test exists |
| Automated tests | FAIL | [C] only a placeholder test |

## Fix order (after approval)

1. Resume backend; rerun database, access-rule and security scans against live data.
2. Lock down `subscriptions`, `profiles` subscription fields, `live_streams` key column, and creator self-signup.
3. Add live-event tickets: event record with price, checkout that takes the price from the server, purchase table, 48-hour window.
4. Point a Stripe webhook at this app; fix retry handling, paid check, refunds, removed fields.
5. Switch Mux to signed playback with short-lived per-viewer tokens issued only to ticket holders; stop exposing playback addresses.
6. Add Mux status webhook instead of per-viewer polling; add player auto-retry.
7. Add encoder (OBS) ingest screen with backup, admin kill switch, manual ticket grant and refund.
8. Per-account live session limit with heartbeat.
9. Receipt and support email; error alerting; correct Stripe business name, statement text and GBP pricing (done by you in Stripe).
10. Publish and connect the real domain.

## Exact next tests (in order, once fixes land)

1. Stripe test mode: buy ticket, confirm webhook 200 in Stripe and purchase row, paywall lifts within 5s.
2. Replay same event; force a failure then retry; confirm exactly one purchase.
3. Refund in Stripe; access removed within 1 minute.
4. Signed-in non-buyer and signed-out visitor: request stream, expect refusal; paste a buyer's link in another browser after expiry, expect failure.
5. Query `live_streams` signed-out: stream key must not be returned.
6. Try to self-insert a subscription or set `is_subscribed`: must be refused.
7. Full rehearsal: OBS at venue bitrate for 3 hours, pull the cable for 30s, switch to backup.
8. Same account on two devices: second is blocked or first is stopped.
9. Load: 2x expected buyers hitting sign-in, checkout and token issue in a 10-minute window; Mux confirms viewer capacity.
10. One real live-mode purchase and refund with your own card, on iPhone, Android and desktop.

## Technical details

- Webhook endpoints found target project `b33cfa21-…`, not this one; API version `2025-03-31.basil`. Functions pin `2025-08-27.basil`, where `subscription.current_period_end`, `invoice.subscription` and `invoice.payment_intent` no longer exist.
- `mux-live-stream.checkCreator` uses `.in(...).maybeSingle()`, which errors on two matching rows.
- `device-validate` reset calls `req.json()` after the body is already consumed.
- Secrets present by name only: Stripe key, Stripe webhook secret, Mux id/secret, RevenueCat webhook auth. Values not read or shown.
- Stripe warns the current key type stops working with its tooling on 11 Jan 2027.
