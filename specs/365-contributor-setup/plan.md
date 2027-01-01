# Implementation Plan: Contributor setup, part 1

**Spec**: [spec.md](spec.md) | **Format contract**: [docs/contributor-catalog.md](../../docs/contributor-catalog.md)

Python 3 standard library and Git. Tests are plain `unittest` files in
`devcontainer.test/`, run by the existing `setup` suite.

## Constitution check

- **One task set per PR**: part 1 is SET-01. Part 2 gets its own sets later.
- **Validate before landing**: nothing in openBenches calls these tools yet, so
  merging SET-01 changes no existing behavior. It still waits for 1.6.2.

## Decisions

- **One data file.** `catalog.json` holds profiles, mappings and grants, so a
  reader needs one file from one commit and the parts cannot disagree.
- **Only fields that a reader needs.** Plan, workspace and account IDs stay in the
  registry.
- **Code is the only rule set.** There is no separate JSON Schema, because two
  checks can disagree. A test compares the field tables in the guide with the
  code.
- **Places, not values.** A message repeats a value only after that value has
  passed its own format rule.
- **Reviewed commit means first-parent history** of the approved branch. A commit
  that only ever existed inside a pull request was never approved as a whole.
- **Registry login types.** `subscription_oauth` and `workspace_access_token`
  become `subscription`. `api_key` and `service_account` become `service-key`.
  Any other type stops the export.
- **No marked grant stops the export**, so a wrong commit cannot publish an empty
  catalog.

## Interfaces

`scripts/contributor_catalog.py`

```python
CATALOG_FILE = "catalog.json"

class CatalogError(ValueError):          # .problems: list[str]
class UnsupportedCatalogVersion(CatalogError)

def check_catalog(files: Mapping[str, bytes]) -> dict
def read_directory(path: pathlib.Path) -> dict[str, bytes]
```

`check_catalog` takes repository-relative paths with `/` separators and returns
the parsed catalog, or raises with every problem found. A program that fetched
only `catalog.json` passes only that. As a command it takes one directory.

`scripts/export-contributor-catalog.py --registry DIR --commit SHA --output DIR [--approved-ref REF]`

Exit codes for both: `0` success, `1` a reported problem, `2` wrong usage.

## Governed invariants

- `docs/contributor-catalog.md` — the catalog format that the private repository,
  the export and every reader rely on.
- `scripts/contributor_catalog.py` — the check that decides which catalogs are
  accepted.
