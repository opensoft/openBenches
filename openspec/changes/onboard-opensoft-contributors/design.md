## Context

Existing parts:

- `scripts/setup-credential-recovery.py` chooses the authentication route. `--choose-route` writes `existing` as soon as `selected_ready()` succeeds.
- `scripts/setup-ai-profiles.sh` skips onboarding for the `existing` route.
- `scripts/setup-workbenches-account.py` signs in to Keycloak with a device code.
- `credential-broker/` verifies Keycloak tokens, checks grants and reads Key Vault with its own identity. It is tested with made-up logins only and its documentation records no live deployment.
- `credential-broker/github_team.py` already binds a Keycloak subject to a numeric GitHub ID.
- The broker refuses a login that contains a renewal token in both of its modes. Claude and Codex subscription logins contain one.
- `scripts/compose-ai-profiles.py` applies per-user grants to profile metadata. It does not produce a vault mapping.
- `scripts/backup-ai-profile-credentials-to-kv.sh` saves logins to Key Vault and restores them for people who have Azure access.
- `scripts/compose-ai-profiles.py`, `scripts/setup-claude-profiles.sh` and `scripts/setup-codex-profiles.sh` reject a profile without an email. `scripts/onboard-ai-profiles.py` also uses the email to recognize its own profile on a rerun.

The tenant registry holds the needed metadata, but also unrelated infrastructure files and encrypted legacy credentials. Contributors should not need access to it.

## Goals / Non-Goals

**Goals**

- A contributor signs in once, with any one of their linked accounts.
- A contributor needs no Azure account and never sees a vault or secret name.
- The broker, not the setup program, decides which logins a contributor receives.
- Existing local credentials and settings survive every outcome, including cancellation. Only a rejected login that this route installed may be replaced, after confirmation.

**Non-Goals** are listed in the proposal.

## Decisions

### 1. Keep a separate private catalog, read by the broker

The catalog contains only the profile list, mapping and grants. The tenant registry stays authoritative, and the catalog is exported from a reviewed registry commit. The broker reads it; contributors do not.

Its approved branch is protected and a bot account opens each change for an administrator to check and approve, because a wrong mapping would release the wrong login. The bot cannot approve or merge. This keeps a real approval step while there is only one administrator (chosen 2027-01-01). It still leaves out email addresses (decision 12).

Alternative: let the broker read the tenant registry. Rejected because the registry also holds unrelated infrastructure files, and the broker needs only a small part of it.

### 2. The broker authorizes each release

A contributor has no Azure role. The broker checks the grant on every request and reads the login with its own identity. Editing local files gives a contributor nothing more.

This concentrates risk: a fault in the broker could expose every login it serves. It therefore has read access only to the secrets it serves, exposes only the two endpoints that contributors need (list and fetch), and holds no real login until it passes a security review.

Alternative: give each contributor direct read access to their own secrets. This was the earlier plan. Rejected because every contributor would need a Microsoft account, Azure roles and a second sign-in.

### 3. One sign-in, with three ways to do it

Keycloak is the single sign-in. A contributor uses whichever account they have:

| Sign-in | Typical user | How it reaches the grant |
| --- | --- | --- |
| GitHub | Outside contributor | Linked GitHub account → Keycloak user → recorded GitHub ID → grant |
| Opensoft Entra | Staff | Linked Entra account → Keycloak user → recorded GitHub ID → grant |
| Keycloak account | Either | Keycloak user → recorded GitHub ID → grant |

Grants keep the numeric GitHub ID, because usernames can change and be reused. The broker takes that ID from a binding an administrator recorded for the Keycloak user, so it does not matter which sign-in was used.

The links must exist first. An administrator confirms that the accounts belong to one person and links them by permanent ID. Keycloak does not link accounts because their emails match, and an unknown account does not create a user. Otherwise someone who controls a matching email could receive another person's logins.

Contributors sign in through the existing `opensoft` realm (chosen 2027-01-01). Linking and the setup client are tried in a test environment before that realm is changed.

Any one sign-in gives full access, so the weakest one sets the security level. All three need a second factor.

A linked GitHub account tells us who the person is. It does not sign in `git` or `gh`, or give setup access to their repositories.

Alternative: put the GitHub ID in the Keycloak token. Possible later, but the broker already supports recorded bindings and does not trust GitHub details from a token.

### 4. One contributor per subscription credential

Refreshing a login on one workstation can invalidate a copy elsewhere, and a provider may not permit sharing. Catalog validation rejects a subscription credential granted to more than one active contributor. Credentials explicitly marked as shareable service keys are exempt.

The administrator's own copy counts as a second user. A login is therefore made fresh for the contributor, saved shortly before handover and not used elsewhere afterwards.

### 5. Use an exact catalog revision

The broker accepts one catalog commit at a time, after running the shared check. It keeps the last accepted commit when a new one fails. Each release records the commit used.

### 6. Keep a local record of what was installed

Setup writes an owner-only record of the profiles it installed: credential ID, provider, profile name and stored version. It contains no vault or secret names. A rerun uses it to avoid touching any other login. An existing `ai-credential-keyvault.json` is neither read nor changed.

### 7. Offer the route before the existing-credentials shortcut

An existing default login must not hide company onboarding. The user can still choose to keep existing credentials, and that remains the result of pressing Enter when credentials are present. Unattended setup never starts this route.

### 8. Review before change

Setup shows providers, profile names and which local credentials already exist. Nothing is written before confirmation. Cancelling or declining leaves files byte-for-byte unchanged.

### 9. Use the stored login first, provider sign-in second

A subscription login renews itself. A Key Vault copy is a snapshot and can stop working after the login is renewed elsewhere. A correct file format does not prove that the login works.

Setup therefore asks the provider whether the login works. If not, it offers the provider's own sign-in. Contributors cannot publish, so a login renewed on their workstation is never saved back.

Alternative: provider sign-in only. Rejected because it ignores logins that are already stored and needs provider account access for everyone. Alternative: let contributors save renewed logins through the broker. Rejected for this release because it needs publish rights and rules for two workstations writing at once.

How each provider's tool reports a rejected login must be checked before the route is built. The check must not itself make the stored copy useless when installation is later cancelled, so it runs only after installation.

### 10. Add an individual mode to the broker

The broker's two modes are for logins used by several people. Both refuse a login that renews itself, because two users renewing it would break each other's copy. Claude and Codex subscription logins renew themselves, so neither mode can release them.

The new individual mode releases the complete login, but only when exactly one contributor has an active grant for it. The broker does not renew it or ask the provider about it; the workstation checks it after installation (decision 9). The shared modes keep their rules.

The broker also tracks which stored version is approved. Logins saved by the existing backup command are unknown to it, so an administrator command marks a saved version as ready. It records the version without printing the login.

Alternative: relax the rule in the existing modes. Rejected because it would also allow unsafe sharing.

### 11. Start with Claude and Codex

Profile metadata supports more providers than the restore command. The first version accepts only providers that this route can install, check and sign in to.

### 12. Accept catalog profiles without an email

The catalog has no email addresses, but the current profile scripts require one. They will accept a profile without an email only when it comes from the catalog. Every other source keeps today's rule.

Relaxing that check is not enough. Onboarding recognizes an installed profile by its email, so a rerun without one would add a second copy under a new name. The route therefore recognizes its own profiles by the catalog's stable credential ID.

Alternative: keep emails in the catalog. Rejected because every reader would see everyone's login. Alternative: use a placeholder address. Rejected because setup would show a false login, and profiles sharing a placeholder could be mistaken for each other. Alternative: ask the contributor for the email. Rejected because the route should ask for nothing that the catalog can answer.

### 13. Build the catalog tools first

The first catalog must be checked before it is published, and the broker needs the same check. The Speckit feature therefore starts with the catalog format, the export tool and the check, all tested with synthetic data. They contain no private data, so they live in openBenches.

The setup route starts only after the deployed broker has passed its tests with a made-up catalog and made-up logins. The real catalog is published after the security review. Implementation is not merged before v1.6.2 ships, so until then the tools run from a reviewed, pinned commit on the feature branch.

The export includes only registry grants marked for the catalog, and stops when one of them uses a wildcard. A pattern can also match profiles added later, including administrator profiles. Unmarked grants, such as an administrator's own, stay as they are.

Alternative: write a separate check in the private catalog repository. Rejected because two checks can disagree. Alternative: build the route before the first catalog. Rejected because a mistake in the format would be found only after the route is finished.

### 14. Run the broker on one small Azure server

The owner chose Azure and approved this setup on 2027-01-01. Creating anything in Azure needs a separate approval.

- **Server:** one small Linux virtual machine running the existing broker container. The broker keeps its records in a local database that must not sit on a network drive and supports one running copy.
- **Identity:** the server's own managed identity, with no stored password. It can read only the individual secrets it serves, and cannot write or delete them.
- **Public access:** a web proxy on the server accepts HTTPS only, limits request size and rate, and passes on only list and fetch. Every other path is refused. The broker itself listens only inside the server.
- **Administration:** no remote login port is open to the internet. Administrators work through Azure's own management access, which needs their Azure sign-in and a second factor.
- **Testing first:** a separate test vault with made-up logins. Access to real secrets is added only after the security review.
- **Recovery:** a daily backup of the server. If it is lost, administrators can mark versions as ready again, because the logins themselves stay in Key Vault.
- **Monitoring:** an alert when the broker stops answering. Logs never contain tokens or logins.

Anyone with administrator rights on this server could act as the broker, so those rights stay as limited as access to the vault itself.

Alternative: Azure Container Apps or App Service. Less upkeep, but their lasting storage is a network share, which the broker's database does not support. Moving there needs a hosted database first. Worth revisiting if one server is no longer enough.

## Flow

1. Choose **Opensoft contributor**.
2. Sign in once through Keycloak, with GitHub, Opensoft Entra or a Keycloak account.
3. Setup asks the broker for the contributor's profiles.
4. Limit the list to the tools selected in setup, then review and confirm the profiles.
5. Request each missing login from the broker and install it.
6. Check each installed login with its provider and offer provider sign-in where it is rejected.
7. Show one result per profile. Rerunning retries only what is missing or rejected.

## Risks / Trade-offs

- **Broker holds every contributor login:** limit its identity to the secrets it serves, review its security before real use, and record each release.
- **Broker outage:** new installs and replacements stop. Installed logins keep working, and provider sign-in remains available to people who can use it.
- **Wrong account link:** it would give one person another's logins. Link by permanent ID after an administrator confirms the owner; refuse automatic links.
- **Weakest sign-in:** each method reaches the same access, so each needs a second factor.
- **Access from outside the company network:** contributors must be able to reach Keycloak and the broker's two endpoints. The owner approved limited public access to the broker on 2027-01-01 (decision 14).
- **One person in every role:** the owner also reviews the broker's security and runs the pilot, because nobody else is available (chosen 2027-01-01). The owner is the broker's author, so this is not an independent review. An automated review by a tool that did not write the code comes first. The pilot uses a separate account without administrator access; otherwise a refusal would prove nothing. It does not show whether someone new can follow the guide.
- **Server upkeep:** the broker server needs security updates and certificate renewal. Both are automatic, and a failure raises an alert.
- **Single broker host:** the current broker supports one running instance. That is enough for the pilot; its record of approved versions must be backed up.
- **Stale catalog:** export from a reviewed registry commit and fail validation when an active grant has no enabled mapping.
- **Out-of-date login:** the provider check finds it. A contributor without access to the provider account needs a fresh login from an administrator.
- **No email in the catalog:** setup cannot tell whether a contributor signed in to the intended provider account. It names the profile, and an administrator tells the contributor which account to use.
- **Access removed after download:** ending a grant does not erase a local copy. Offboarding must revoke or replace the provider login.
- **Partial success:** keep successful profiles, report the others and exit with a non-success result. Bench setup continues.
- **Release scope:** this is larger than the plan approved on 2026-12-30 and depends on a live service. Do not merge the implementation until v1.6.2 has shipped. openProfiler may replace this route in v1.8.

## Migration Plan

1. Reconcile and review the registry mapping.
2. Define the catalog format, then build and test the export and the check.
3. Add the broker's individual mode, GitHub ID grants, catalog reading and the command that marks a version ready. Test with made-up logins.
4. Configure Keycloak linking and the setup client in a test environment.
5. Deploy the broker with made-up logins and complete the security review.
6. Create the private catalog and publish the first version with one pilot grant.
7. Build the setup route and test it against the deployed broker with made-up logins.
8. Enable the pilot's real login and complete one attended pilot with an account that has no administrator access.
9. Add remaining contributors.

Steps 1 to 4 can run at the same time.

To roll back, disable the contributor profiles at the broker and remove the route. Direct Key Vault recovery for administrators and installed logins continue to work.

## Open Questions

None. The owner settled the remaining questions on 2027-01-01.
