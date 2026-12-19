## Context

1.7 has its own device suite and source lock. Copying all of main would
introduce unrelated product changes. Dropping missing checks is not acceptable.

## Decisions

Keep the manifest and policy identical to main at 34b7ca3e. Load 1.7 from
the candidate's own VERSION and lock. Check selected command paths and exercise
the evidence gate on temporary synthetic reports, never on real workers.
Use a read-only hosted PR job restricted to the development branch.

## Risks / Trade-offs

This integrates the testing engine, not deployment or the official workflow.
Live and protected verification require separate authorization. The development
branch must be reconciled with trusted main again before a release freeze.
