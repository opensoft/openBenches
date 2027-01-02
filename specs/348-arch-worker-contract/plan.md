# Offline implementation plan

Validate the real release manifest contract against typed fixture profiles for
KVM or Hyper-V. Model a private disk and fresh identities per allocation. Make
cleanup verifiable and keep the stopped golden image immutable.

Use standard-library Python and local fixtures. Check failure modes and verify
the diff contains no changes to existing release files or live tooling.
