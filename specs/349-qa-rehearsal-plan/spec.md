# Plan and simulate release rehearsals (#349)

A rehearsal should identify the exact inputs that select suites. An old run
or a notification must not allow a different attempt to proceed.

The planner SHALL select from an immutable local candidate using the existing
release policy. Simulations SHALL NOT issue release evidence or start workers.

Scope: one offline task set. No activation or release changes. See
openspec/changes/plan-offline-release-rehearsals/ for the decision and acceptance scenarios.
