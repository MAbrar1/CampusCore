# ID Card Engine boundary

This package currently provides deterministic print-geometry preflight tests only. It does not yet render PDF, embed fonts, produce printer sheets, sign/encrypt credentials or talk to printers. The template contract is `contracts/id-card-template.schema.json`; the security profile is `docs/architecture/ID_CREDENTIAL_PROFILE.md`.

Do not revive the v6.1 `CC1` plaintext signed QR token or copy its demo private keys. Implement rendering and credential issuance as separately reviewed adapters, with deterministic rendering, embedded licensed fonts, trim/bleed/safe boxes, batch identity/template version pinning, PDF preflight and hardware calibration tests.
