# Preserve verification after a storage move

As a workstation operator I can repair the metadata for a running migration snapshot without installing, stopping or adopting a container. Scope: 365Bench and cloudBench. The OpenSpec change `repair-bench-snapshots` defines identity and safety requirements.

A missing record has actionable guidance; a mismatch blocks repair. A repeated repair with the same identity is a no-op. Discovery never writes. No credentials or Compose payloads belong in the receipt.
