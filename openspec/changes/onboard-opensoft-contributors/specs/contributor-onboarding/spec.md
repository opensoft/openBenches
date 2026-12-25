## ADDED Requirements

### Requirement: Contributor route is always discoverable
Interactive AI account setup SHALL offer an **Opensoft contributor** route whether or not the selected tools already have credentials. Unattended setup MUST NOT start this route.

#### Scenario: Default login already exists
- **WHEN** a user opens AI account setup with an existing default Claude or Codex login
- **THEN** setup offers the contributor route and an option to keep the existing credentials

#### Scenario: User accepts the default with credentials present
- **WHEN** selected credentials already exist and the user presses Enter
- **THEN** setup keeps them and does not contact GitHub or Azure for company onboarding

### Requirement: Contributor enters no vault identifiers
The contributor route MUST obtain the tenant, subscription, vault and secret names from the approved catalog and MUST NOT ask the contributor to enter them.

#### Scenario: New contributor completes setup
- **WHEN** a contributor with a valid grant selects the route on a clean workstation
- **THEN** the only account actions requested are GitHub sign-in, profile review and Azure sign-in

### Requirement: Only granted profiles are requested
Setup MUST match the signed-in GitHub user to one active grant and MUST request only secrets mapped to profiles in that grant.

#### Scenario: Catalog contains other contributors' profiles
- **WHEN** the mapping contains profiles outside the contributor's grant
- **THEN** setup does not install those profiles or request their secrets

#### Scenario: Contributor has no grant
- **WHEN** no active grant matches the signed-in user's GitHub ID
- **THEN** setup explains how to request access and changes no files

### Requirement: Changes require review
Setup MUST show the selected providers, profile names and existing local credentials before writing anything.

#### Scenario: Contributor cancels the review
- **WHEN** the contributor declines or cancels
- **THEN** profile manifests, mappings and credentials remain byte-for-byte unchanged

### Requirement: Existing local data is preserved
The route MUST preserve default logins, personal profiles, unrelated company profiles, existing credentials and any custom vault mapping.

#### Scenario: Custom mapping exists
- **WHEN** the workstation already has a user-managed Key Vault mapping
- **THEN** setup stores its filtered mapping separately and leaves the custom mapping unchanged

#### Scenario: Profile name conflicts
- **WHEN** a granted profile conflicts with an unmanaged local profile
- **THEN** setup reports the conflict and does not replace the local profile

### Requirement: Restore uses the guarded workflow
Credentials MUST be restored through the existing guarded Key Vault workflow, using device-code sign-in when no suitable Azure session exists.

#### Scenario: Azure sign-in is needed
- **WHEN** the workstation has no session for the catalog's tenant
- **THEN** the sign-in address and code remain visible until sign-in succeeds, expires or is cancelled

#### Scenario: A different tenant is active
- **WHEN** the resulting Azure session belongs to another tenant
- **THEN** setup stops before requesting a secret

### Requirement: Results are clear and secret-safe
Setup SHALL report every requested profile as restored, kept, no access or failed. Output and logs MUST NOT contain credentials, tokens or decoded claims.

#### Scenario: Some secrets are denied
- **WHEN** Azure allows one granted secret and denies another
- **THEN** setup keeps the restored profile, identifies the denied profile and explains how to retry

#### Scenario: Setup is run again
- **WHEN** a contributor reruns the route after a partial result
- **THEN** existing credentials are kept and only missing credentials are requested

### Requirement: Failures identify the blocked step
Setup MUST distinguish missing GitHub access, missing grant, invalid catalog, blocked Azure sign-in and denied secret access.

#### Scenario: Catalog repository is inaccessible
- **WHEN** GitHub does not allow the user to read the catalog
- **THEN** setup says that catalog access is unavailable and does not begin Azure sign-in
