# Prompt library

Atomic build prompts for CampusCore. Each prompt is one small phase with its own goal, inputs, file list, steps, acceptance checks and stop conditions. Large phases distract coding assistants, so none of these asks for more than one outcome.

- `INDEX.md`: every prompt, its dependencies and feature IDs.
- `00_OPERATING_RULES.md`: shared rules, applied to every prompt.
- Phase folders `00-` to `09-`: the prompts.

Order: Foundation, Data and tenancy, Console, Sync, Money, School day, ID, Branding, then feature families, then Hardening. Release R1 (the spine) is complete when Foundation, Data, Console, Sync and the credential prompts pass. Feature families are independent of each other once their dependencies pass.

Prompt files are generated from `tools/prompt_data/` by `tools/build_prompts.py`. Edit the data, not the output.
