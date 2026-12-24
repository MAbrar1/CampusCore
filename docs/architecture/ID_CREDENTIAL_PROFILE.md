# CampusCore v9 — QR Credential & Verification Security Profile

## 1. Decision

The legacy prototype signs a compact payload but does not encrypt it. A signature proves authenticity/integrity, not confidentiality. It is reference-only and must not be used to issue production cards. v7 uses an opaque, versioned, tenant-scoped credential with authenticated encryption (AEAD). A separate signature may authenticate a wrapper or issuer key metadata; this does not replace encryption.

## 2. QR content policy

The QR carries only a compact credential envelope: version, issuer/tenant key ID, opaque credential reference, audience/context, issued-at, not-before, expiry, random nonce, encrypted claims and authentication tag; optional Ed25519 signature over the canonical envelope. The encrypted claims contain minimum necessary identifiers for attendance/verification, including the tenant-scoped student subject id, and a credential status version. Do **not** put plaintext name, date of birth, CNIC, phone number, home address, guardian data, medical data or student record details into a QR.

## 3. Cryptographic requirements

- Use a vetted platform crypto implementation or audited library; do not implement AES/GCM, key derivation or signature formats manually.
- AEAD: AES-256-GCM or an approved equivalent. 96-bit nonce uniqueness per key is mandatory. A nonce must never be reused under the same key. Authentication tag is verified before claims are consumed.
- Per-tenant data-encryption keys are unique and wrapped by KMS/HSM; per-purpose key IDs and rotation windows are explicit. Do not embed private keys in app builds.
- Issuer signature: Ed25519 may bind issuer/version/audience/envelope fields for offline verification. Public keys are pinned through signed keyset updates. Private signing material stays server-side or in a managed HSM.
- Key rotation: active + retiring key IDs; old keys verify until expiry/rotation window ends; emergency revoke requires fresh keyset/online check where possible.
- Constant-time library operations and strict canonical serialization; reject duplicate JSON keys, unknown critical versions, invalid sizes and malformed base64url.

## 4. Online and offline verification

Online verifier calls a privacy-minimized endpoint using credential reference and signed request nonce. It returns valid/revoked/expired/unknown with minimum display fields and audit reference. Public verification is rate-limited, does not enumerate student names, and never returns personal details to anonymous visitors.

For offline gate/attendance, an enrolled verifier device holds a scoped public keyset and bounded signed revocation/status cache. It validates issuer, AEAD/signature, tenant/branch audience, validity window, revocation cache age and verifier policy. When cache age exceeds policy, it returns `verification freshness unknown` and requires supervised/manual path; it must not claim fresh revocation state.

## 5. Card designer integration

QR is a data-bound element with displayed version, min physical size, quiet zone, error correction, contrast and payload preview using non-real sample data. The designer never reveals decrypted production claims in the template UI. QR export is generated from the server-authorized issuance service or Edge-scoped issuance service, not arbitrary client signing.

## 6. Revocation and lifecycle

Credential state machine: `draft → issued → active → suspended/revoked/expired/replaced`. Reissue increments credential version and invalidates prior reference. Card lost/stolen flow revokes the credential, queues device revocation updates and records actor/reason. Revocation and issue logs are retained according to tenant policy.

## 7. Privacy and data retention

QR scanning purpose is logged when required, but logs store credential reference/hash and verifier context, not raw QR image or plaintext sensitive claims. Anonymous public verification must return only the minimum public attestation, such as `Valid credential issued by [school identity]` where public identity is enabled. Never return student/staff profile fields.

## 8. Verification tests

Test valid token, tampered ciphertext, wrong tenant/audience, wrong key ID, duplicate nonce rejection policy, expired token, not-yet-valid token, revoked credential, stale offline cache, unknown version, malformed encoding, key rotation, clock skew, scan replay and rate limit. Include fuzz/property tests for parser and canonical envelope. All test fixtures use non-real sample identities.
