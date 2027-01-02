## 1. Governance and Handoff

- [x] 1.1 Owner approves the release, the separate private catalog and one contributor per subscription credential. Approved 2026-12-25 for v1.6.2; moved to v1.6.3 on 2026-12-29.
- [x] 1.2 Owner chooses who runs the pilot: the owner, using a separate account without administrator access. Chosen 2027-01-01.
- [x] 1.3 Owner chooses stored Key Vault logins first, with provider sign-in as the fallback. Approved 2026-12-30.
- [x] 1.4 Owner chooses one Keycloak sign-in with the broker, and no Azure account for contributors. Chosen 2027-01-01.
- [x] 1.5 Owner approves this revised change. Approved 2027-01-01.
- [x] 1.6 Owner chooses the Keycloak realm (`opensoft`), where the broker runs and how contributors reach it (design decision 14), and who reviews its security (the owner). Chosen 2027-01-01.
- [ ] 1.7 After 1.5, hand implementation to one Speckit feature without duplicating its executable task list here. The feature builds the catalog tools in 2.2 first.

## 2. Groundwork

These can run at the same time.

- [ ] 2.1 Reconcile the tenant registry mapping and approve or exclude every unmatched entry.
- [ ] 2.2 Define the catalog format, then build the export and the check and test them with synthetic data.
- [ ] 2.3 Add the broker's individual mode, grants by recorded GitHub ID, catalog reading and the command that marks a version ready. Test them with synthetic logins, and confirm the shared modes still refuse renewable logins.
- [ ] 2.4 Confirm how the Claude and Codex tools report a login that the provider rejects.

## 3. Sign-in and Broker Service

- [ ] 3.1 After 1.6, configure GitHub and Entra sign-in, the setup client and a second factor for every method in a test environment. Confirm that an unlinked account with a matching email is refused.
- [ ] 3.2 Confirm that one test user reaches the same grant through GitHub, Entra and a direct Keycloak sign-in.
- [ ] 3.3 After the owner approves creating the Azure resources, deploy the broker with its own Azure identity and synthetic logins only. Confirm that another user's profile, publication and direct vault access are refused.
- [ ] 3.4 Run an independent automated review of the broker, then complete the owner's security review and resolve the blocking findings.

## 4. Catalog and Setup Route

- [ ] 4.1 Create the private catalog repository, protect its approved branch, and require validation and approval by an administrator. Set up a bot account that can open changes but not approve or merge them, and confirm that both are refused.
- [ ] 4.2 Build the setup route after 3.3, and test it against the deployed broker with synthetic logins.
- [ ] 4.3 After 2.1 and 3.4, confirm the pilot's accounts, link them, and add their registry grant with a numeric GitHub ID and explicit profile names. Then export, check and publish the first catalog.
- [ ] 4.4 Save a fresh login for each of the pilot's profiles, stop using it elsewhere and mark it ready.

## 5. Acceptance

- [ ] 5.1 Verify the three sign-in methods, preservation, cancellation, denial, conflict, missing-email, rejected-login, ended-grant, broker-outage and rerun scenarios with synthetic data.
- [ ] 5.2 Verify the public diff contains no private identifiers or credentials.
- [ ] 5.3 Complete an attended pilot on a clean workstation, using the separate pilot account and no saved administrator sign-in: with one sign-in and no Azure account, the contributor's Claude or Codex profile opens and another person's profile is refused.
- [ ] 5.4 Verify the administrator can add and fully remove the pilot by following the guide.
- [ ] 5.5 Update #225 and #227 with the accepted evidence and remaining scope.
