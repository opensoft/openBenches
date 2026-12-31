## Why

Setup can already sign in to Azure and restore AI profile credentials from Key Vault. A new Opensoft contributor still cannot use it without help: they must obtain a mapping file from an administrator or type tenant, subscription, vault and secret names. Setup also skips profile onboarding whenever the selected AI tools already have credentials, so an ordinary personal login hides the company route ([#227](https://github.com/opensoft/openBenches/issues/227)).

Contributors need one setup choice that uses an approved, ready-made mapping and gives them only their own profiles.

## What Changes

- Add an **Opensoft contributor** route to AI account setup. It is offered even when default AI credentials already exist.
- Read the approved profile list, Key Vault mapping and user grants from a small private catalog repository, using the contributor's own GitHub sign-in.
- Combine the grant with the mapping, show the resulting profiles for review, and request only those secrets.
- Reuse the existing guarded restore for Azure device-code sign-in, validation and atomic installation.
- Check that each restored subscription login works, and offer the provider's own sign-in when it does not.
- Report a separate result for each profile, with a next step.
- Define the catalog contract, including reviewed changes, one user per subscription login, and administrator grant, handover and removal steps.
- Define the catalog format and build its export and check before the setup route, so the first catalog can be published and checked.
- Accept catalog profiles without an email address, because the catalog contains none.
- Support Claude and Codex profiles first.
- Preserve existing logins, personal profiles and custom vault mappings.

## Capabilities

### New Capabilities

- `contributor-onboarding`: The setup route from GitHub sign-in to restored, usable company profiles.
- `contributor-catalog`: The private metadata contract that supplies profiles, mappings and grants.

### Modified Capabilities

None. This change builds on `key-vault-profile-restore` from the `govern-ai-credential-custody` change and does not relax its requirements. The restore command gains clearer results; its safety checks stay the same.

## Impact

- openBenches: catalog format, export and check, AI account route selection, profile composition and installation without an email, recovery filtering, tests and setup documentation.
- Private catalog repository: new, metadata only. It is exported from the tenant registry, which stays the source of truth.
- Tenant registry: before the first catalog is published, the approved mapping must be reconciled, and each contributor grant must be marked for the catalog, with a numeric GitHub ID and explicit profile names.
- Azure: administrators create one custom role that reads vault details only, assign it to a contributors group, and assign secret-level read access per person. Setup never creates or changes access.
- Related issues: supports [#225](https://github.com/opensoft/openBenches/issues/225) and covers the Opensoft Key Vault path of [#227](https://github.com/opensoft/openBenches/issues/227). File, cloud-drive and other-company imports in #227 remain separate.

## Non-Goals

- openProfiler import, company identity-provider sign-in or the credential broker.
- Creating Azure roles, GitHub memberships, vault secrets or AI provider accounts from setup.
- Sharing one subscription login between contributors.
- Saving renewed logins from contributor workstations back to Key Vault.
- Providers other than Claude and Codex.
- Supporting organizations other than Opensoft in this change.
- Changing, delaying or requalifying v1.6.2.
- Publishing or qualifying v1.6.3.
