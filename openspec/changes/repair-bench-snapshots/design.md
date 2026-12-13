## Context

Docker Compose retains original paths in labels even after a workstation storage move.

## Goals / Non-Goals

Repair verification for two retained system benches. Never replay Compose, mount storage, reconstruct evidence from a name, or authorize normal lifecycle operations.

## Decisions

- Keep a private local receipt rather than depending on the old mount. Revalidate checkout, labels, container and image IDs and the live tag on every read.
- Only a missing original can fall back to a matching receipt or an operator-supplied pair of files. Reject conflicts. Validate the backup as data, not executable configuration.
- Keep metadata repair separate from stopped-only recovery. No writes during discovery.

## Risks / Trade-offs

A restored override can contain private configuration → keep the import private and out of the receipt. Concurrent replacement → recheck before saving and bind to immutable identity.

## Migration Plan

No bulk migration. Existing stopped recovery remains available. Prior installers can ignore the new receipt without affecting Docker.
