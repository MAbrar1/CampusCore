# Universal definition of done

A feature is done only when all of these are true and recorded with a label (VERIFIED executed, STATIC reviewed not run, ASSUMED).

1. Catalogue ID and module acceptance pack scenarios are covered by tests.
2. Permission check on the server, tested for allowed and denied roles, tenant and branch.
3. Works at its offline tier. T1 features have an offline test and an idempotent replay test.
4. Sensitive classes use append-only or review-item conflict handling, never last-write-wins.
5. Audit event written for state changes, with actor and reason where policy requires.
6. Every screen has loading, empty, error, offline and permission-denied states.
7. English and Urdu strings, right-to-left layout checked, no hard-coded school identity.
8. Accessibility: 44 px touch targets, visible focus, 4.5:1 text contrast, screen-reader labels.
9. No PII in logs, analytics or notifications beyond the minimum.
10. Migration is forward-only, reversible by a documented path, and tested on empty and populated data.
11. The applicable controls of `docs/spec/FEATURE_ENHANCEMENT_OVERLAY.md` (ten universal controls plus the module row) are listed in the implementation evidence, or marked not applicable with a reason.
12. Documentation and the catalogue row `status` updated in the same change.
