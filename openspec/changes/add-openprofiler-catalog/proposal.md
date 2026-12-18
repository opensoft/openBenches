# Use the hosted openProfiler catalog

## Why

Company onboarding in #228 needs server-side visibility checks. Giving a workstation a full restricted catalog exposes records before local filtering.

## What Changes

Offer an explicit hosted company action and a matching composer mode for the authenticated v1 list, preview and apply endpoints. Require a pinned openProfiler local planner and separate private catalog access token. Keep existing personal setup available and preserve active provider homes.

## Impact

The new path imports managed metadata only. Credential delivery, launches, source migration and release qualification remain separate. The implementation handoff is [257](../../../specs/257-openprofiler-catalog/spec.md).
