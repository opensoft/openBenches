## Why

Issue #251 needs a repeatable check of the 1.7 registry across reconnects.
Registration, approval and continued authorization are distinct decisions.

## What Changes

Exercise the existing registry locally with synthetic data and a disposable
database. Hand off to specs/251-device-trust-offline/.

## Impact

Tests only. No real SSH, sign-in, infrastructure, or release gate changes.
