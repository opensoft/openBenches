## Why

Migrated 365Bench and cloudBench containers can outlive their original Compose overrides. Setup should distinguish a missing record from a conflicting identity without risking an active bench.

## What Changes

- Allow an operator to verify a private backup pair and save a durable, identity-bound receipt.
- Offer a metadata-only Repair action, never replace a running container, and retain stopped-only recovery.

## Capabilities

### New Capabilities

- `bench-snapshot-repair`: preserve local migration evidence across storage changes.

### Modified Capabilities

None.

## Impact

Setup inventory, terminal UI, local state and fixtures only. Implementation: `specs/256-durable-bench-snapshots`.
