## Context

The current one-use controller uses KVM. A second host backend must meet
the same native guest and cleanup requirements before it can be considered.

## Decisions

Validate the real release manifest contract against typed fixture profiles for
KVM or Hyper-V. Model a private disk and fresh identities per allocation. Make
cleanup verifiable and keep the stopped golden image immutable.

## Risks / Trade-offs

This is an offline contract, not proof of a working host. Keep operational
adapters, secrets, dispatch and release gates outside this change.
