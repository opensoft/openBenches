## ADDED Requirements

### Requirement: Catalog is private and contains metadata only
The catalog MUST be stored in a private repository separate from the tenant registry and MUST contain only profile metadata, vault mappings and contributor grants.

#### Scenario: Unrelated or secret material is added
- **WHEN** a catalog change contains a credential payload, encrypted credential or infrastructure file
- **THEN** validation rejects the change

#### Scenario: Catalog contains a login email
- **WHEN** a profile or grant contains an email address
- **THEN** validation rejects the change

### Requirement: Catalog changes are reviewed
The catalog's approved branch MUST be protected. Every change MUST pass catalog validation and be approved by an administrator other than its author. Contributors MUST have read access only.

#### Scenario: A change points to another tenant or vault
- **WHEN** a catalog change alters the tenant, subscription or vault
- **THEN** it cannot reach the approved branch without validation and an administrator's approval

### Requirement: Catalog lists only supported providers
The first schema version MUST accept only Claude and Codex profiles. Validation MUST reject a grant or mapping for any other provider.

#### Scenario: A grant names an unsupported provider
- **WHEN** an active grant names a Gemini, Grok or GLM profile
- **THEN** catalog validation fails

### Requirement: Public source contains no vault mapping
openBenches MUST NOT contain the catalog's tenant, subscription, secret mapping or contributor grants. It MAY contain the catalog repository's locator.

#### Scenario: Public tests need a catalog
- **WHEN** onboarding is tested in openBenches
- **THEN** the tests use synthetic identities, profiles and vault identifiers

### Requirement: Catalog is versioned and complete
The catalog MUST declare a supported schema version and the tenant registry commit it was exported from. Every active grant MUST resolve to active profiles with exactly one enabled mapping each.

#### Scenario: Granted profile has no mapping
- **WHEN** an active grant names a profile without an enabled mapping
- **THEN** catalog validation fails

#### Scenario: Workstation does not support the schema
- **WHEN** setup reads an unsupported schema version
- **THEN** it asks the user to update openBenches and changes no files

### Requirement: Setup reads one exact revision
Setup MUST resolve the approved branch to a commit, read all catalog files from that commit and record the commit with the managed local metadata.

#### Scenario: Catalog changes during setup
- **WHEN** a newer catalog commit appears after files are fetched
- **THEN** setup continues with files from the original commit only

### Requirement: Grants use an immutable identity
Each grant MUST contain the contributor's numeric GitHub user ID, login, status and explicit profile names. Matching MUST use the numeric ID, and wildcards MUST be rejected.

#### Scenario: A login is reused by another person
- **WHEN** the login matches a grant but the numeric ID does not
- **THEN** setup treats the user as having no grant

### Requirement: Subscription credentials are individual
A subscription credential MUST NOT be granted to more than one active contributor. A service key MAY be shared only when its catalog record explicitly permits it.

#### Scenario: Two contributors receive the same subscription profile
- **WHEN** two active grants select the same subscription credential
- **THEN** catalog validation fails

### Requirement: A stored subscription login has one user
A subscription login offered to a contributor MUST be used by that contributor only. Administrator guidance MUST require a fresh login, saved to Key Vault shortly before handover, and no further use of that login anywhere else. The catalog MUST record whether each credential is a subscription login or a service key.

#### Scenario: Administrator prepares a subscription login
- **WHEN** an administrator saves a login for a contributor
- **THEN** the administrator's own copy is retired before the contributor restores it

#### Scenario: Administrator kept using the login
- **WHEN** the same login is still used on another workstation
- **THEN** the handover is incomplete and a fresh login is required

### Requirement: Contributor accounts are matched before access is given
Before granting access, an administrator MUST confirm that the contributor has an active Microsoft account in the catalog's tenant and that it belongs to the same person as the grant's GitHub ID. This record MUST stay in the private tenant registry, not in the catalog.

#### Scenario: Microsoft account is missing
- **WHEN** a contributor has a GitHub grant but no account in the tenant
- **THEN** the administrator does not activate the grant

### Requirement: Azure enforces secret access
Each contributor MUST have read access only to secrets in their grant. A catalog grant MUST NOT be treated as authorization to read a secret.

#### Scenario: Contributor edits a local mapping
- **WHEN** a contributor adds another person's secret to the local mapping
- **THEN** Azure denies the read and no credential is installed

### Requirement: Vault details access is separate and minimal
Contributors MUST receive vault-level access through a role whose only permission is reading the vault resource's details. The role MUST NOT allow listing or reading secrets, keys or certificates, or changing the vault. Setup MUST NOT create or assign roles.

#### Scenario: Contributor has both permissions
- **WHEN** a contributor has the vault-details role and read access to one granted secret
- **THEN** the existing vault check passes and that secret can be restored

#### Scenario: Contributor has only the vault-details role
- **WHEN** a contributor without secret-level access tries to list or read a secret
- **THEN** Azure denies the request

#### Scenario: Vault-details role is missing
- **WHEN** the vault check is denied before any secret is requested
- **THEN** setup reports missing vault access, explains whom to ask and changes no credentials

### Requirement: Access removal covers downloaded credentials
Administrator guidance MUST require removal of the grant and Azure access, and revocation or replacement of any provider login the contributor downloaded.

#### Scenario: Contributor leaves
- **WHEN** an administrator removes a contributor
- **THEN** the removal is complete only after catalog access, contributors group membership, secret-level access and the provider login are all addressed
