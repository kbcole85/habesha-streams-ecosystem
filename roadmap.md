# Roadmap: London boxing live PPV readiness

Full audit: .lovable/plan/production-readiness-audit-london-boxing-live-ppv-2026-12-27.md

Waiting on: Cloud credits (backend cannot resume without them). Ticket price decided: £10 GBP.

- [ ] 1. Resume backend; re-run database, access-rule and security checks on live data (blocked: Cloud credits)
- [ ] 2. Lock down subscriptions, profiles subscription fields, live_streams stream key, creator self-signup
- [ ] 3. Live-event tickets: event record with server-side price, purchase table, 48-hour window, ticket £10 GBP
- [ ] 4. Stripe webhook pointed at this app; fix retry handling, paid check, refunds, removed API fields
- [ ] 5. Mux signed playback with short-lived per-viewer tokens for ticket holders only
- [ ] 6. Mux status webhook instead of per-viewer polling; player auto-retry
- [ ] 7. Encoder (OBS) ingest screen with backup, admin kill switch, manual ticket grant, refund
- [ ] 8. Per-account live session limit with heartbeat
- [ ] 9. Receipt/support email, error alerting; owner corrects Stripe business name, statement text, GBP pricing
- [ ] 10. Publish and connect the real domain

# Roadmap: English, Tigrinya (ትግርኛ) and Amharic (አማርኛ)

Not started: workspace ran out of credits before any app file was changed.

- [ ] 11. Language system with a persistent language selector (navigation, footer, sign-in page)
- [ ] 12. Ethiopic fonts bundled with the app (Noto Sans/Serif Ethiopic), layout checks on phone and desktop
- [ ] 13. Translate navigation, viewer, creator and admin screens, event pages, checkout labels, errors and screen-reader labels
- [ ] 14. Tests for language switching and missing translations; list of translations needing native review (all Tigrinya and Amharic text is unreviewed until a native speaker checks it)
- [ ] 15. Legal pages: keep English as the binding version, translated notice on top
- [ ] 16. Note at checkout that the Stripe-hosted payment page is not available in Tigrinya or Amharic
- [ ] 17. After backend resumes: translation fields for content metadata (video and live event title, descriptions, genre in Tigrinya and Amharic)
- [ ] 18. After backend resumes: localized app-owned receipts and notifications, using each user's saved language
