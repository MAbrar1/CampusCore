# CON-03 · Super Admin: branch provisioning

**Phase:** Super Admin Console · **Depends on:** CON-01 · **Features:** SA-02, MB-02, MB-09

## Goal
Only Super Admin provisions branches; tenant admins can request.

## Read first
- `docs/spec/PRODUCT_SPEC.md`

## Files you may touch
- `server/internal/branch/**`
- `apps/super_admin/lib/features/branches/**`

## Steps
1. Branch belongs to one tenant; limit comes from entitlement.
2. Tenant admin submits a change request; super admin approves.
3. Approval creates the branch and an audit event.

## Acceptance
- [ ] Over-limit create returns a clear error
- [ ] Request flow end to end

## Tests to add
- API and RLS tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
