# Design

## Context
Layer 1a supplies both CLIs to each developer image.

## Goals / Non-Goals
Make the installed versions deterministic. Keep the factory pin and its dependency lock outside this change.

## Decisions
Use exact npm and PyPI releases. Require the two installed launchers to return their expected versions. Refresh skills from isolated generated samples, preserving local routing and repository shape rules.

## Risks / Trade-offs
An unavailable package blocks the build. Keep the prior images and skills for rollback. Compare the candidate with the factory baseline before proposing a separate migration.
