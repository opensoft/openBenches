## Context

The 1.7 implementation in specs/028-device-trust stores grants in SQLite.

## Decisions

Use the actual broker registry and an injected clock, reload from the same
temporary database, and assert the exact allowed source for each destination
and context. Do not call the SSH service or impersonate a live OIDC issuer.

## Risks / Trade-offs

Reloading a registry is not a device reboot. A sync result models a lease;
it does not establish that a real SSH server enforces expiry.
