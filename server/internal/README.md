# Server packages

All packages are standard-library only and covered by tests (`go test ./... -race`).

| Package | Purpose | Key invariants | Not implemented yet |
|---|---|---|---|
| `lease` | Signed offline lease (CL2) and keyring | Binds tenant/device; revocation epoch; rollback → read-only; max offline age | Online issuance endpoint, HSM signer |
| `trial` | Trial lifecycle state machine | 10–15 day grant, reason + idempotency on every action, no silent deletion | Persistence adapter |
| `money` | Integer minor-unit arithmetic | No floats; overflow-checked; lossless allocation | Multi-currency FX |
| `ledger` | Double-entry journal validation | Balanced; append-only; reversals mirror original | PostgreSQL store |
| `audit` | Tamper-evident hash chain | Strict sequence; detects edit/delete/reorder/insert | Persistence, external anchoring |
| `credential` | CC8 sealed QR credentials | AES-256-GCM sealed claims + Ed25519 envelope; rotation; revocation freshness | KMS key custody, issuance API |
| `syncproc` | Sync push core | Idempotent replay; sequence gaps retry; no LWW on sensitive classes | PostgreSQL inbox, signed receipts |
| `httpx` | Middleware chain | No query/body/auth logging; panic recovery; tenant required | OIDC authenticator |
| `serve` | Server runner | Timeouts, graceful shutdown, readiness gating | — |

Planned boundaries (not yet code): `identity`, `tenant`, `policy`, `branch`, `storage`, `messaging`, `metering`, `backup`, `edge`.
