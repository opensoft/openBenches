# Repository Agent Instructions

<!-- OPENSPEC-SPECKIT-GLOBAL:START -->
## Shared Agent Protocols

Read `$HOME/.agents/AGENTS.md` for user-global workflow rules, including the
OpenSpec/Speckit protocol and project bootstrap contract.
<!-- OPENSPEC-SPECKIT-GLOBAL:END -->

## Repository Scope

- `workBenches` owns shared launcher and layered-image source files.
- Each bench under `devBenches/` is a separate repository and submodule.
- Run image, container, and Docker validation through the declared bench tooling.
- Preserve unrelated changes in the parent checkout and in bench submodules.

<!-- SPECKIT START -->
Active implementation plan: `specs/181-docker-flight-recorder/plan.md` (bounded, local-only Docker/WSL diagnosis; no automatic recovery).
<!-- SPECKIT END -->

## Tenant system connections

For access to tenant-managed systems, read `.agents/skills/system-access/SKILL.md` and discover the `bench-access` capability. Environment enrollment and target grants are separate from installing the CLI.
