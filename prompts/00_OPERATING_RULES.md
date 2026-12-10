# Operating rules (read once, apply to every prompt)

These rules are short on purpose. Each prompt is a small, single-purpose phase. Do exactly that phase and nothing else.

1. **One prompt, one outcome.** Do not start work from another prompt, even if it looks easy. Note it in your report instead.
2. **Read before you write.** Open every file listed under *Read first*. If a listed file is missing, stop and report.
3. **Stay inside *Files you may touch*.** If the work needs another file, stop and report why. A shared file (tokens, schema, contracts) is changed only by the prompt that owns it.
4. **Catalogue is the registry.** Feature IDs come from `docs/spec/FEATURE_CATALOGUE.csv`. Never invent an ID. Never mark a feature done without evidence.
5. **Security defaults.** Server checks permission, tenant and branch on every command. Money is integer minor units. Money, attendance, marks, roles, consent and identity never use last-write-wins. No PII in logs.
6. **Tenant identity is data.** No school name, logo, colour or phone number in code, tests or fixtures except obviously fake sample data marked as such.
7. **Verify honestly.** Run the tests you wrote. Report each result as VERIFIED (ran and passed), STATIC (read only) or ASSUMED. If you could not run something, say so. Never claim a pass you did not see.
8. **Small diffs.** Prefer the smallest change that meets the acceptance list. No drive-by refactors.
9. **Report format.** End with: what changed (files), how you verified (labels), what you did not do, and any blocker.

## Size guard
A prompt should touch about 12 files or fewer. If yours needs more, stop and propose a split instead of continuing.

## Definition of done
`docs/engineering/DEFINITION_OF_DONE.md` applies to every feature prompt.
