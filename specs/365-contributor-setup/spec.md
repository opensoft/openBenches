# Feature Specification: Contributor setup

**Feature branch**: `365-contributor-setup`
**Governing change**: `openspec/changes/onboard-opensoft-contributors/`
**Issue**: opensoft/openBenches#365
**Release**: 1.6.3. Nothing here merges before 1.6.2 has shipped.

This one feature covers both parts of the issue. The OpenSpec change holds the
requirements; this file says what each part delivers.

- **Part 1, catalog tools:** specified below and built now.
- **Part 2, sign-in and setup route:** no tasks yet. On 2027-01-01 the owner
  chose one Keycloak sign-in with the credential broker in place of direct Azure
  access. Part 2 is added here after the OpenSpec change is revised and approved.

## User stories (part 1)

### US1 - Check a catalog (P1)

An administrator or an automated review checks a catalog repository before it is
published. Whatever reads the published catalog later uses the same check.

**Independent test**: run the check on the synthetic example, then on copies
with one fault each.

1. **Given** a valid catalog, **when** it is checked, **then** the check passes
   and returns the catalog.
2. **Given** a file or field the format does not list, an email address, a
   credential, another provider, or a wildcard, **when** it is checked, **then**
   the check fails and says where the problem is.
3. **Given** an active grant for a profile that is missing, inactive or has no
   enabled mapping, **then** the check fails.
4. **Given** one subscription login in two active grants, **then** the check
   fails. A service key passes only if it is marked shareable.
5. **Given** an unknown schema version, **then** the check reports an
   unsupported version and advises updating openBenches.
6. **Given** a value that fails its check, **then** the message names its place
   and not the value.

### US2 - Export a catalog (P2)

An administrator creates the catalog from a reviewed commit of the tenant
registry.

**Independent test**: export from a synthetic registry in a temporary Git
repository.

1. **Given** marked grants with full profile names, **when** the export runs,
   **then** it writes only the granted profiles, their mappings and the marked
   grants, without email addresses, and the result passes the check.
2. **Given** a marked grant without a numeric GitHub ID or with a wildcard,
   **then** the export stops and leaves any existing catalog unchanged.
3. **Given** a grant that is not marked, **then** it is left out and the export
   continues.
4. **Given** a commit that is not in the approved branch's first-parent history,
   **then** the export stops.
5. **Given** the same commit twice, **then** both files are identical.

## Functional requirements (part 1)

- **FR-001**: The format MUST be documented in `docs/contributor-catalog.md`
  with a synthetic example that passes the check.
- **FR-002**: There MUST be one check, usable as a command and from Python. The
  export MUST use it on the complete result before writing.
- **FR-003**: The tools MUST use only the Python standard library and Git, and
  MUST work without the setup route, GitHub access or Azure access.
- **FR-004**: The export MUST read the registry from the named commit, never
  from the working tree, and MUST read no credential file.
- **FR-005**: The export MUST refuse to write inside an openBenches checkout.
- **FR-006**: Tests and examples MUST use synthetic identities and vault details.

## Out of scope (part 1)

Creating the private catalog repository, changing the tenant registry, Azure
access, the broker, and the setup route.
