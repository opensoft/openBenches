## 1. Governance and Handoff

- [x] 1.1 Owner approves the release, the separate private catalog and one contributor per subscription credential. Approved 2026-12-25 for v1.6.2; moved to v1.6.3 on 2026-12-29.
- [ ] 1.2 Owner names a non-administrator for the pilot.
- [x] 1.3 Owner chooses stored Key Vault logins first, with provider sign-in as the fallback. Approved 2026-12-30.
- [ ] 1.4 After section 2 is complete, hand implementation to one Speckit feature without duplicating its executable task list here.

## 2. Private Prerequisites

- [ ] 2.1 Reconcile the tenant registry mapping and approve or exclude every unmatched entry.
- [ ] 2.2 Protect the catalog's approved branch and require an administrator's review. Publish and validate the first private catalog from a reviewed registry commit.
- [ ] 2.3 Administrator reviews and creates the vault-details role with only `Microsoft.KeyVault/vaults/read`, then assigns it to a contributors group on the vault.
- [ ] 2.4 Administrator confirms the pilot's Microsoft account matches their GitHub ID, saves a fresh login for each granted profile, stops using it elsewhere, then assigns the pilot **Key Vault Secrets User** on their granted secrets only.
- [ ] 2.5 With the pilot's account, confirm that the vault check passes, a granted secret restores, and listing secrets or reading another person's secret is denied.
- [ ] 2.6 Confirm how the Claude and Codex tools report a login that the provider rejects.

## 3. Acceptance

- [ ] 3.1 Verify the route, preservation, cancellation, denial, conflict, rejected-login, ended-grant and rerun scenarios with synthetic data.
- [ ] 3.2 Verify the public diff contains no private identifiers or credentials.
- [ ] 3.3 Complete an attended pilot on a clean workstation: the contributor's Claude or Codex profile opens and another person's secret is refused.
- [ ] 3.4 Verify the administrator can add and fully remove the pilot by following the guide.
- [ ] 3.5 Update #225 and #227 with the accepted evidence and remaining scope.
