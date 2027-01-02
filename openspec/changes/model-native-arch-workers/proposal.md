## Why

The current one-use controller uses KVM. A second host backend must meet
the same native guest and cleanup requirements before it can be considered.

## What Changes

The offline model SHALL reject unsuitable hosts and incomplete case sets,
and SHALL NOT register a runner or treat a simulation as native acceptance.

## Impact

Offline only; the one-use native controller stays unchanged. Handoff: specs/348-arch-worker-contract/
