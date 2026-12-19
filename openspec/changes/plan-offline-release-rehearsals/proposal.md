## Why

A rehearsal must follow the candidate's version, not the controller's checkout.
A previous waiver or consent must not roll forward.

## What Changes

Add a non-dispatching planner and lifecycle simulation for #349. Reuse the
existing candidate manifest selection rules, check independently supplied pins
and exercise consent and cleanup failures. Handoff: specs/349-qa-rehearsal-plan.

## Impact

Offline tools and tests only. No runner registration, signing key access,
workflow edits, new release evidence, notifications or release permissions.
