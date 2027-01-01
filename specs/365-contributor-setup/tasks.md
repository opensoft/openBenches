# Tasks: Contributor setup, part 1

**Input**: [spec.md](spec.md), [plan.md](plan.md), [format contract](../../docs/contributor-catalog.md)

| Set | Outcome | Task IDs | Parent set(s) | Fast verification | Safe intermediate state |
| --- | --- | --- | --- | --- | --- |
| SET-01 | An administrator can export and check a contributor catalog | T001-T004 | None | `python3 devcontainer.test/test-contributor-catalog.py && python3 devcontainer.test/test-export-contributor-catalog.py` | Nothing in openBenches calls the tools. Merge only after 1.6.2 ships. |

## Foundation

- [X] T001 [O] Document the catalog format in docs/contributor-catalog.md — files: `docs/contributor-catalog.md` — verify: `test -s docs/contributor-catalog.md`

## US1 - Check a catalog

- [X] T002 [US1] [O] Build the catalog check, its synthetic example and tests — files: `scripts/contributor_catalog.py`, `config/contributor-catalog.example.json`, `devcontainer.test/test-contributor-catalog.py` — verify: `python3 devcontainer.test/test-contributor-catalog.py`

## US2 - Export a catalog

- [X] T003 [US2] [O] Build the export from a registry commit, with tests on a synthetic registry — files: `scripts/export-contributor-catalog.py`, `devcontainer.test/test-export-contributor-catalog.py` — verify: `python3 devcontainer.test/test-export-contributor-catalog.py`

## Wiring

- [X] T004 [O] Run both test files in the setup suite and link the guide from the ownership guide — files: `config/release-tests.json`, `.github/workflows/credential-recovery.yml`, `docs/ai-credential-ownership.md` — verify: `python3 devcontainer.test/test-release-automation.py`

## Part 2

No tasks yet. Add them here after the revised OpenSpec change is approved.
