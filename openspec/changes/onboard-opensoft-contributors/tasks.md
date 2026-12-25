## 1. Governance and Handoff

- [x] 1.1 Owner approves v1.6.2 scope, the separate private catalog and one contributor per subscription credential. Approved 2026-12-25.
- [ ] 1.2 Owner names a non-administrator for the pilot.
- [ ] 1.3 Hand implementation to one Speckit feature without duplicating its executable task list here.

## 2. Private Prerequisites

- [ ] 2.1 Reconcile the tenant registry mapping and approve or exclude every unmatched entry.
- [ ] 2.2 Publish and validate the first private catalog from a reviewed registry commit.
- [ ] 2.3 Confirm the pilot can read only their own secrets and that the restore workflow accepts that access level.

## 3. Acceptance

- [ ] 3.1 Verify the route, preservation, cancellation, denial, conflict and rerun scenarios with synthetic data.
- [ ] 3.2 Verify the public diff contains no private identifiers or credentials.
- [ ] 3.3 Complete an attended pilot on a clean workstation: the contributor's Claude or Codex profile opens and another person's secret is refused.
- [ ] 3.4 Verify the administrator can add and fully remove the pilot by following the guide.
- [ ] 3.5 Update #225 and #227 with the accepted evidence and remaining scope.
