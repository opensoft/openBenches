## 1. Governance and Handoff

- [x] 1.1 Owner approves the release, the separate private catalog and one contributor per subscription credential. Approved 2026-12-25 for v1.6.2; moved to v1.6.3 on 2026-12-29.
- [ ] 1.2 Owner names a non-administrator for the pilot. Needed before 2.3.
- [x] 1.3 Owner chooses stored Key Vault logins first, with provider sign-in as the fallback. Approved 2026-12-30.
- [ ] 1.4 After this change is approved, hand implementation to one Speckit feature without duplicating its executable task list here. The feature builds the catalog tools in 3.1 first.
- [ ] 1.5 Start the setup route only after sections 2 and 3 are complete.

## 2. Access and Login Checks

These need no new code and can run at the same time as 3.1.

- [ ] 2.1 Reconcile the tenant registry mapping and approve or exclude every unmatched entry.
- [ ] 2.2 Administrator reviews and creates the vault-details role with only `Microsoft.KeyVault/vaults/read`, then assigns it to a contributors group on the vault.
- [ ] 2.3 Administrator confirms the pilot's Microsoft account matches their GitHub ID, saves a fresh login for each granted profile, stops using it elsewhere, then assigns the pilot **Key Vault Secrets User** on their granted secrets only.
- [ ] 2.4 With the pilot's account and a hand-made mapping file, confirm that the vault check passes, a granted secret restores, and listing secrets or reading another person's secret is denied. Keep the file out of every repository and delete it after the test.
- [ ] 2.5 Confirm how the Claude and Codex tools report a login that the provider rejects.

## 3. First Catalog

- [ ] 3.1 Define the catalog format, then build the export and the check and test them with synthetic data.
- [ ] 3.2 Create the private catalog repository, protect its approved branch, and require validation and approval by an administrator other than the author.
- [ ] 3.3 After 2.1, add the pilot's registry grant, marked for the catalog, with their numeric GitHub ID and explicit profile names. Then export, check and publish the first catalog from a reviewed registry commit.

## 4. Acceptance

- [ ] 4.1 Verify the route, preservation, cancellation, denial, conflict, missing-email, rejected-login, ended-grant and rerun scenarios with synthetic data.
- [ ] 4.2 Verify the public diff contains no private identifiers or credentials.
- [ ] 4.3 Complete an attended pilot on a clean workstation: the contributor's Claude or Codex profile opens and another person's secret is refused.
- [ ] 4.4 Verify the administrator can add and fully remove the pilot by following the guide.
- [ ] 4.5 Update #225 and #227 with the accepted evidence and remaining scope.
