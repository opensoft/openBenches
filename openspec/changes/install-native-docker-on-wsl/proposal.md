# Install native Docker on Ubuntu WSL

## Why

On a fresh Ubuntu WSL distro the Windows Docker Desktop launcher can be on
PATH without a usable engine. Setup offers Start even though there is no
native service to start.

## Change

Recognize the Windows launcher separately from an installed engine and offer
an approved, distro-local Ubuntu package install. Keep existing Docker engines
and configured contexts unchanged. Scope live validation to the disposable
QA distro; do not update release tags, publishing workflows, or downloads.

Implementation and verification: `specs/254-wsl-native-docker-setup/`.
