## ADDED Requirements

### Requirement: Lost migration evidence
Setup SHALL identify missing migration records separately from invalid ownership and accept private matching backups for 365Bench and cloudBench only.

#### Scenario: Repair a migrated bench
- **WHEN** the operator requests Repair with valid evidence and the same checkout, service, image and container
- **THEN** setup saves a private durable receipt without running Compose or changing the container, image, mounts or lifecycle permissions

#### Scenario: Verify after temporary storage disappears
- **WHEN** the original migration files and import are absent but the receipt matches the validated live identity
- **THEN** setup recognizes the retained snapshot and continues to block normal update and removal

#### Scenario: Contradictory evidence
- **WHEN** a present pin conflicts, the image tag moves, or the checkout or container no longer matches
- **THEN** setup does not trust the old receipt or silently substitute a backup for the conflict
