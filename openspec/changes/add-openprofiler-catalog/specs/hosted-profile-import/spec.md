## ADDED Requirements

### Requirement: Review scoped company profiles

Company setup SHALL fetch only the authenticated company subset and compare reviewed metadata with local state before any import.

#### Scenario: Existing personal login

- **WHEN** the user selects a company with an existing personal profile
- **THEN** the hosted import is available and confirmation preserves unrelated metadata and credentials

#### Scenario: Authorization changes during review

- **WHEN** a new decision denies the selected profile or the reviewed record changes
- **THEN** setup stops and requires a fresh preview without falling back to local grants
