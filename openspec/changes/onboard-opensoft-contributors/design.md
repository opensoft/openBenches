## Context

Existing parts:

- `scripts/setup-credential-recovery.py` chooses the authentication route. `--choose-route` writes `existing` as soon as `selected_ready()` succeeds.
- `scripts/setup-ai-profiles.sh` skips onboarding for the `existing` route.
- `scripts/onboard-ai-profiles.py` can read a GitHub registry, but clones the whole repository.
- `scripts/compose-ai-profiles.py` applies per-user grants to profile metadata. It does not produce a vault mapping.
- `scripts/backup-ai-profile-credentials-to-kv.sh restore` signs in with a device code, checks tenant, vault, tags and payload, and preserves existing files. Without filters it selects every enabled mapping entry. It accepts any mapping file through `--manifest`.
- `scripts/compose-ai-profiles.py`, `scripts/setup-claude-profiles.sh` and `scripts/setup-codex-profiles.sh` reject a profile without an email. `scripts/onboard-ai-profiles.py` also uses the email to recognize its own profile on a rerun.

The tenant registry holds the needed metadata, but also unrelated infrastructure files and encrypted legacy credentials. Contributors should not need access to it.

## Goals / Non-Goals

**Goals**

- A contributor enters no tenant, subscription, vault or secret identifier.
- A contributor's setup requests only secrets granted to that contributor.
- Azure, not the setup program, enforces access to secret values.
- Existing local credentials and settings survive every outcome, including cancellation. Only a rejected login that this route installed may be replaced, after confirmation.

**Non-Goals** are listed in the proposal.

## Decisions

### 1. Publish a separate private catalog

The catalog repository contains only the profile list, mapping and grants. The tenant registry stays authoritative, and the catalog is exported from a reviewed registry commit.

Alternative: give contributors read access to the tenant registry. Rejected because it exposes far more than onboarding needs. Alternative: put the mapping in openBenches. Rejected because this repository is public.

Readers of the catalog can see every listed profile and grant, so it leaves out email addresses (decision 12). The repository must stay private. Its approved branch is protected and each change needs an administrator other than the author, because a wrong tenant or vault would send every contributor to the wrong place.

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

The need for the role comes from the restore code and Azure role definitions. It must be confirmed with a real contributor account before the route is built, not at the end of the pilot.

### 3. Bind grants to the GitHub numeric user ID

Logins can be renamed and reused. A grant records both the numeric ID and login. The ID must match; a different login is reported as a warning.

### 4. One contributor per subscription credential

Refreshing a login on one workstation can invalidate a copy elsewhere, and a provider may not permit sharing. Catalog validation rejects a subscription credential granted to more than one active contributor. Credentials explicitly marked as shareable service keys are exempt.

The administrator's own copy counts as a second user. A login is therefore made fresh for the contributor, saved shortly before handover and not used elsewhere afterwards.

### 5. Fetch an exact revision

Setup resolves the catalog's default branch to a commit, reads only the required files at that commit, validates them, and records the commit. It uses the signed-in GitHub session and does not clone the repository.

### 6. Keep the managed mapping separate

The filtered mapping is written to its own owner-only file. An existing `ai-credential-keyvault.json` is never replaced or merged. The managed mapping is passed to the restore command explicitly. It also records which logins this route installed, so that a rerun never touches any other login.

### 7. Offer the route before the existing-credentials shortcut

An existing default login must not hide company onboarding. The user can still choose to keep existing credentials, and that remains the result of pressing Enter when credentials are present. Unattended setup never starts this route.

### 8. Review before change

Setup shows providers, profile names and which local credentials already exist. Nothing is written before confirmation. Cancelling or declining leaves files byte-for-byte unchanged.

### 9. Use the stored login first, provider sign-in second

A subscription login renews itself. A Key Vault copy is a snapshot and can stop working after the login is renewed elsewhere. The current restore checks only the format of the file, so an unusable login would look restored, and a rerun would keep it.

Setup therefore asks the provider whether the login works. If not, it offers the provider's own sign-in. Contributors have read access only, so a login renewed on their workstation is never saved back.

Alternative: provider sign-in only. Rejected because it ignores logins that are already stored and needs provider account access for everyone. Alternative: let contributors save renewed logins to Key Vault. Rejected for this release because it needs write access and rules for two workstations writing at once.

How each provider's tool reports a rejected login must be checked before the route is built. The check must not itself make the stored copy useless when installation is later cancelled, so it runs only after installation.

### 10. Extend the restore command's results

The current restore reports a denied secret as a general failure, and stops without its own message when the vault check is denied. Its safety checks stay unchanged, but it gains a machine-readable result for each profile and a separate result for denied access.

### 11. Start with Claude and Codex

Profile metadata supports more providers than the restore command. The first version accepts only providers that this route can restore, check and sign in to.

### 12. Accept catalog profiles without an email

The catalog has no email addresses, but the current profile scripts require one. They will accept a profile without an email only when it comes from the catalog. Every other source keeps today's rule.

Relaxing that check is not enough. Onboarding recognizes an installed profile by its email, so a rerun without one would add a second copy under a new name. The route therefore recognizes its own profiles by the catalog's stable credential ID.

Alternative: keep emails in the catalog. Rejected because every reader would see everyone's login. Alternative: use a placeholder address. Rejected because setup would show a false login, and profiles sharing a placeholder could be mistaken for each other. Alternative: ask the contributor for the email. Rejected because the route should ask for nothing that the catalog can answer.

### 13. Build the catalog tools first

The first catalog must be checked before it is published, and setup needs the same check. The Speckit feature therefore starts with the catalog format, the export tool and the check, all tested with synthetic data. They contain no private data, so they live in openBenches.

The setup route starts only after the first catalog is published and the Azure test has passed. Implementation is not merged before v1.6.2 ships, so until then the tools run from a reviewed, pinned commit on the feature branch.

The Azure test does not wait for the catalog. An administrator makes a mapping file by hand with only the pilot's profiles and passes it to the current restore command. The file stays out of every repository and is deleted after the test.

The export includes only registry grants marked for the catalog, and stops when one of them uses a wildcard. A pattern can also match profiles added later, including administrator profiles. Unmarked grants, such as an administrator's own, stay as they are.

Alternative: write a separate check in the private catalog repository. Rejected because two checks can disagree. Alternative: build the route before the first catalog. Rejected because a mistake in the format would be found only after the route is finished.

## Flow

1. Choose **Opensoft contributor**.
2. Sign in to GitHub if needed.
3. Fetch and validate the catalog.
4. Match the grant, limit it to the tools selected in setup, then review and confirm the profiles.
5. Write managed profile metadata and the filtered mapping.
6. Sign in to Azure with the displayed code and restore each missing credential.
7. Check each installed login with its provider and offer provider sign-in where it is rejected.
8. Show one result per profile. Rerunning retries only what is missing or rejected.

## Risks / Trade-offs

- **Stale catalog:** export from a reviewed registry commit and fail validation when an active grant has no enabled mapping.
- **Out-of-date login:** the provider check finds it. A contributor without access to the provider account needs a fresh login from an administrator.
- **No email in the catalog:** setup cannot tell whether a contributor signed in to the intended provider account. It names the profile, and an administrator tells the contributor which account to use.
- **Device-code sign-in blocked by tenant policy:** report it and leave credentials unchanged. No fallback weakens policy.
- **Access removed after download:** removing a grant or Azure role does not erase a local copy. Offboarding must revoke or replace the provider login.
- **Partial success:** keep successful profiles, report the others and exit with a non-success recovery result. Bench setup continues.
- **Release scope:** planned for v1.6.3, a small release after v1.6.2. The v1.6.2 code is frozen, so do not merge the implementation until v1.6.2 has shipped. Until v1.6.3, contributors still need a mapping file for the Key Vault restore. openProfiler may replace this route in v1.8.

## Migration Plan

1. Reconcile and review the registry mapping.
2. Create the vault-details role, the contributors group and the pilot's secret-level access.
3. Confirm both Azure permissions with the pilot's account and a hand-made mapping file.
4. Confirm how the Claude and Codex tools report a rejected login.
5. Define the catalog format, then build and test the export and the check.
6. Create the private catalog and publish the first version with one pilot grant.
7. Build the setup route and test it with synthetic data. Do not start until steps 3, 4 and 6 are complete.
8. Complete one attended pilot with a non-administrator.
9. Add remaining contributors.

Step 5 can run at the same time as steps 1 to 4.

To roll back, remove the route. Existing manual recovery and restored credentials continue to work.

## Open Questions

- Which contributor will run the pilot? Needed before step 2. Owner: release owner.
