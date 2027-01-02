## Why

Setup can already restore AI profile credentials from Key Vault, but each person needs Azure access and a mapping file. A new Opensoft contributor has neither. Setup also skips profile onboarding whenever the selected AI tools already have credentials, so an ordinary personal login hides the company route ([#227](https://github.com/opensoft/openBenches/issues/227)).

Contributors need one setup choice and one sign-in. They should receive only their own profiles and never need an Azure or Key Vault account.

## What Changes

- Add an **Opensoft contributor** route to AI account setup. It is offered even when default AI credentials already exist.
- Use one company sign-in through Keycloak, with a linked GitHub account, a linked Opensoft Entra account or a Keycloak account.
- Deploy the existing credential broker. It finds the contributor's grant and releases only their own logins, using its own Key Vault access.
- Add a broker mode for individual subscription logins. The existing modes refuse logins that renew themselves.
- Show the granted profiles for review before anything is written.
- Check that each installed login works, and offer the provider's own sign-in when it does not.
- Report a separate result for each profile, with a next step.
- Keep the approved profiles, mappings and grants in a private catalog exported from the tenant registry. The broker reads it; contributors do not.
- Accept catalog profiles without an email address, because the catalog contains none.
- Support Claude and Codex profiles first.
- Preserve existing logins, personal profiles and custom vault mappings.

**Changed from the version approved on 2026-12-30:** contributors no longer sign in to GitHub and Azure separately, read the catalog or receive Azure roles. The broker and Keycloak sign-in, previously excluded, are now part of this change.

## Capabilities

### New Capabilities

- `contributor-onboarding`: The setup route from one company sign-in to usable company profiles.
- `contributor-broker`: Account linking and the service that releases each contributor's own logins.
- `contributor-catalog`: The private metadata contract that supplies profiles, mappings and grants.

### Modified Capabilities

None. The administrator's direct Key Vault restore keeps working as it does today. This change extends the broker described in `specs/027-company-credential-sync` and does not relax its rules for shared logins.

## Impact

- openBenches: account route selection, company sign-in, broker client, broker individual mode, catalog format, export and check, profile installation without an email, tests and documentation.
- Keycloak: GitHub and Entra as linked sign-in methods, a public client for setup, the broker audience and a second factor for every method.
- Broker: a deployed, reviewed and monitored service with its own Azure identity.
- Private catalog repository: new, metadata only, readable by administrators and the broker.
- Tenant registry: contributor grants marked for the catalog, with numeric GitHub IDs and explicit profile names, and the private record of who owns each linked account.
- Azure: read access for the broker's identity only. No contributor roles.
- Related issues: supports [#225](https://github.com/opensoft/openBenches/issues/225) and covers the Opensoft Key Vault path of [#227](https://github.com/opensoft/openBenches/issues/227). File, cloud-drive and other-company imports in #227 remain separate.

## Non-Goals

- openProfiler import.
- Creating Keycloak users, account links, Azure roles, vault secrets or AI provider accounts from setup.
- Giving contributors GitHub repository access. A linked GitHub account proves who they are; it does not sign in `git` or `gh`.
- Sharing one subscription login between contributors.
- Saving renewed logins from contributor workstations back to Key Vault.
- Background synchronization, broker-side renewal and the maintenance worker.
- Providers other than Claude and Codex, and organizations other than Opensoft.
- Changing, delaying or requalifying v1.6.2.
- Publishing or qualifying v1.6.3.
