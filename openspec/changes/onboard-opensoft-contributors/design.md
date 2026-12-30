## Context

Existing parts:

- `scripts/setup-credential-recovery.py` chooses the authentication route. `--choose-route` writes `existing` as soon as `selected_ready()` succeeds.
- `scripts/setup-ai-profiles.sh` skips onboarding for the `existing` route.
- `scripts/onboard-ai-profiles.py` can read a GitHub registry, but clones the whole repository.
- `scripts/compose-ai-profiles.py` applies per-user grants to profile metadata. It does not produce a vault mapping.
- `scripts/backup-ai-profile-credentials-to-kv.sh restore` signs in with a device code, checks tenant, vault, tags and payload, and preserves existing files. Without filters it selects every enabled mapping entry.

The tenant registry holds the needed metadata, but also unrelated infrastructure files and encrypted legacy credentials. Contributors should not need access to it.

## Goals / Non-Goals

**Goals**

- A contributor enters no tenant, subscription, vault or secret identifier.
- A contributor's setup requests only secrets granted to that contributor.
- Azure, not the setup program, enforces access to secret values.
- Existing local credentials and settings survive every outcome, including cancellation.

**Non-Goals** are listed in the proposal.

## Decisions

### 1. Publish a separate private catalog

The catalog repository contains only the profile list, mapping and grants. The tenant registry stays authoritative, and the catalog is exported from a reviewed registry commit.

Alternative: give contributors read access to the tenant registry. Rejected because it exposes far more than onboarding needs. Alternative: put the mapping in openBenches. Rejected because this repository is public.

Readers of the catalog can see every listed profile and grant. Those fields are metadata, but the repository must stay private.

### 2. A grant selects; Azure authorizes

The grant decides what setup displays and requests. It is not a security boundary, because a user can edit local files. Each contributor therefore receives read access to individual secrets, not to the whole vault.

Before reading a secret, the current restore runs `az keyvault show` to confirm that the vault is in the approved subscription. That needs the management action `Microsoft.KeyVault/vaults/read`. The built-in **Key Vault Secrets User** role has no management actions, so a user with only secret-level access would be stopped at this check.

Contributors therefore receive two separate permissions:

| Permission | Scope | Assigned to |
| --- | --- | --- |
| Custom role with the single action `Microsoft.KeyVault/vaults/read` and no data actions | The vault | Contributors group |
| Built-in **Key Vault Secrets User** | Each granted secret | The individual contributor |

The custom role shows vault settings. It cannot list or read secrets. The existing vault check stays unchanged.

Alternative: remove the vault check. Rejected because it weakens a requirement of `key-vault-profile-restore`. Alternative: the built-in **Key Vault Reader** role. Rejected because it exposes metadata for every secret, including names.

The need for the role comes from the restore code and Azure role definitions. The pilot must confirm it with a real contributor account.

### 3. Bind grants to the GitHub numeric user ID

Logins can be renamed and reused. A grant records both the numeric ID and login. The ID must match; a different login is reported as a warning.

### 4. One contributor per subscription credential

Refreshing a login on one workstation can invalidate a copy elsewhere, and a provider may not permit sharing. Catalog validation rejects a subscription credential granted to more than one active contributor. Credentials explicitly marked as shareable service keys are exempt.

### 5. Fetch an exact revision

Setup resolves the catalog's default branch to a commit, reads only the required files at that commit, validates them, and records the commit. It uses the signed-in GitHub session and does not clone the repository.

### 6. Keep the managed mapping separate

The filtered mapping is written to its own owner-only file. An existing `ai-credential-keyvault.json` is never replaced or merged. The managed mapping is passed to the restore command explicitly.

### 7. Offer the route before the existing-credentials shortcut

An existing default login must not hide company onboarding. The user can still choose to keep existing credentials, and that remains the result of pressing Enter when credentials are present. Unattended setup never starts this route.

### 8. Review before change

Setup shows providers, profile names and which local credentials already exist. Nothing is written before confirmation. Cancelling or declining leaves files byte-for-byte unchanged.

## Flow

1. Choose **Opensoft contributor**.
2. Sign in to GitHub if needed.
3. Fetch and validate the catalog.
4. Match the grant, then review and confirm the profiles.
5. Write managed profile metadata and the filtered mapping.
6. Sign in to Azure with the displayed code and restore each missing credential.
7. Show one result per profile. Rerunning retries only what is missing.

## Risks / Trade-offs

- **Stale catalog:** export from a reviewed registry commit and fail validation when an active grant has no enabled mapping.
- **Device-code sign-in blocked by tenant policy:** report it and leave credentials unchanged. No fallback weakens policy.
- **Access removed after download:** removing a grant or Azure role does not erase a local copy. Offboarding must revoke or replace the provider login.
- **Partial success:** keep successful profiles, report the others and exit with a non-success recovery result. Bench setup continues.
- **Release scope:** planned for v1.6.3, a small release after v1.6.2. The v1.6.2 code is frozen, so do not merge the implementation until v1.6.2 has shipped. Until v1.6.3, contributors still need a mapping file for the Key Vault restore. openProfiler may replace this route in v1.8.

## Migration Plan

1. Reconcile and review the registry mapping.
2. Create the private catalog, the vault-details role, the contributors group and one pilot grant with matching secret-level access.
3. Implement and test with synthetic data.
4. Complete one attended pilot with a non-administrator.
5. Add remaining contributors.

To roll back, remove the route. Existing manual recovery and restored credentials continue to work.

## Open Questions

- Which contributor will run the pilot? Owner: release owner.
