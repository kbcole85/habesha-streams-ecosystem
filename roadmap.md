# Roadmap: London boxing live PPV readiness

Full audit: .lovable/plan/production-readiness-audit-london-boxing-live-ppv-2026-12-27.md

Waiting on: Cloud credits (backend cannot resume without them); ticket price and currency from the owner.

- [ ] 1. Resume backend; re-run database, access-rule and security checks on live data (blocked: Cloud credits)
- [ ] 2. Lock down subscriptions, profiles subscription fields, live_streams stream key, creator self-signup
- [ ] 3. Live-event tickets: event record with server-side price, purchase table, 48-hour window (needs price)
- [ ] 4. Stripe webhook pointed at this app; fix retry handling, paid check, refunds, removed API fields
- [ ] 5. Mux signed playback with short-lived per-viewer tokens for ticket holders only
- [ ] 6. Mux status webhook instead of per-viewer polling; player auto-retry
- [ ] 7. Encoder (OBS) ingest screen with backup, admin kill switch, manual ticket grant, refund
- [ ] 8. Per-account live session limit with heartbeat
- [ ] 9. Receipt/support email, error alerting; owner corrects Stripe business name, statement text, GBP pricing
- [ ] 10. Publish and connect the real domain
