## ADDED Requirements

### Requirement: Contributor route is always discoverable
Interactive AI account setup SHALL offer an **Opensoft contributor** route whether or not the selected tools already have credentials. Unattended setup MUST NOT start this route.

#### Scenario: Default login already exists
- **WHEN** a user opens AI account setup with an existing default Claude or Codex login
- **THEN** setup offers the contributor route and an option to keep the existing credentials

#### Scenario: User accepts the default with credentials present
- **WHEN** selected credentials already exist and the user presses Enter
- **THEN** setup keeps them and does not contact Keycloak or the broker for company onboarding

### Requirement: One sign-in is enough
The contributor route MUST need only one company sign-in, made through Keycloak. The contributor MAY use a linked GitHub account, a linked Microsoft Entra account or a Keycloak account. Each MUST lead to the same Keycloak user and the same grant. Setup MUST NOT ask for a second company sign-in, an Azure sign-in or access to the catalog repository.

#### Scenario: Contributor uses GitHub
- **WHEN** a contributor signs in to Keycloak with their linked GitHub account
- **THEN** setup receives the profiles in their grant without another company sign-in

#### Scenario: Staff member uses Microsoft Entra
- **WHEN** a staff member signs in with their linked Opensoft Entra account
- **THEN** setup receives the same profiles as it would after a GitHub sign-in by that person

#### Scenario: Contributor uses a Keycloak account
- **WHEN** a contributor signs in with their Keycloak account directly
- **THEN** setup receives the same profiles as with either linked account

#### Scenario: Account is not linked
- **WHEN** a person signs in with a GitHub or Entra account that is not linked to an approved Keycloak user
- **THEN** setup explains how to request access and changes no files

### Requirement: Contributor sees no vault details
The contributor route MUST NOT ask for or show a tenant, subscription, vault or secret name, and MUST NOT write one to the workstation.

#### Scenario: New contributor completes setup
- **WHEN** a contributor with a valid grant selects the route on a clean workstation
- **THEN** the only account actions requested are one company sign-in, profile review and, for a login that no longer works, provider sign-in

### Requirement: Catalog profiles work without an email
Setup MUST accept a catalog profile that has no email address. It MUST NOT ask for that email, invent one or read one from a credential. Profiles from every other source MUST still have a valid email. Setup MUST recognize a profile that this route installed by its catalog credential ID, not by an email.

#### Scenario: Granted profile has no email
- **WHEN** a contributor confirms a catalog profile without an email
- **THEN** setup installs the profile and shows its name wherever it would otherwise show an email

#### Scenario: Setup is rerun for a profile without an email
- **WHEN** a contributor reruns the route for a profile it already installed
- **THEN** setup reuses that profile and does not add a second copy under another name

#### Scenario: Profile from another source has no email
- **WHEN** a profile that did not come from the catalog has no email
- **THEN** setup rejects it as it does today

#### Scenario: Provider sign-in is needed
- **WHEN** setup offers provider sign-in for a profile without an email
- **THEN** it names the profile and says that an administrator can tell the contributor which provider account to use

### Requirement: Only granted profiles are requested
Setup MUST show only the profiles that the broker lists for the signed-in contributor, and MUST request only those that the contributor confirms.

#### Scenario: Catalog contains other contributors' profiles
- **WHEN** the catalog contains profiles outside the contributor's grant
- **THEN** the broker does not list them and setup does not show or request them

#### Scenario: Contributor has no grant
- **WHEN** the sign-in succeeds but the contributor has no active grant
- **THEN** setup explains how to request access and changes no files

#### Scenario: A granted tool was not selected
- **WHEN** the grant includes Claude and Codex but the user selected only Claude in setup
- **THEN** setup installs only the Claude profiles and says that granted Codex profiles were skipped

### Requirement: Changes require review
Setup MUST show the selected providers, profile names and existing local credentials before writing anything.

#### Scenario: Contributor cancels the review
- **WHEN** the contributor declines or cancels
- **THEN** profile manifests, records and credentials remain byte-for-byte unchanged

### Requirement: Existing local data is preserved
The route MUST preserve default logins, personal profiles, unrelated company profiles, existing credentials and any custom vault mapping. The only exception is a rejected login that this route installed, which it MAY replace after confirmation.

#### Scenario: Custom mapping exists
- **WHEN** the workstation already has a user-managed Key Vault mapping
- **THEN** setup neither reads nor changes it

#### Scenario: Profile name conflicts
- **WHEN** a granted profile conflicts with an unmanaged local profile
- **THEN** setup reports the conflict and does not replace the local profile

### Requirement: Logins come from the broker and are installed safely
Setup MUST get stored logins only from the company broker over HTTPS, using the contributor's own sign-in. It MUST check the expected profile, provider and format before installing, write owner-only files atomically and never replace a file it did not install. The company sign-in MUST be separate from any GitHub, Azure or company session already on the workstation, and MUST NOT outlive the setup run unless the user already uses company sign-in there.

#### Scenario: Company sign-in is needed
- **WHEN** the workstation has no usable company session
- **THEN** the sign-in address and code remain visible until sign-in succeeds, expires or is cancelled

#### Scenario: Broker is unavailable
- **WHEN** setup cannot reach the broker
- **THEN** it says so, changes no files, and profiles that are already installed keep working

#### Scenario: Broker returns the wrong profile
- **WHEN** a response does not match the requested profile and provider
- **THEN** setup installs nothing for that profile and reports it as failed

### Requirement: A restored login is proven to work
After installing a subscription login, setup MUST check it with the provider before reporting it as restored. The check MUST run through the provider's own tool in that profile and MUST NOT print credentials. A valid file format alone MUST NOT count as restored. When the check cannot reach the provider, setup MUST report the profile as not checked.

#### Scenario: Stored login still works
- **WHEN** the provider accepts the installed login
- **THEN** setup reports the profile as restored

#### Scenario: Stored login is out of date
- **WHEN** the provider rejects the installed login
- **THEN** setup reports that sign-in is needed and offers it

#### Scenario: Provider cannot be reached
- **WHEN** the check fails because of the network or a provider outage
- **THEN** setup keeps the login, reports it as not checked and does not ask for a new sign-in

### Requirement: Provider sign-in is the fallback
When a stored login is missing, denied or rejected by the provider, setup MUST offer the provider's own sign-in for that profile. Setup MUST NOT send the resulting login to the broker or Key Vault. Declining MUST leave other profiles unaffected.

#### Scenario: Contributor signs in directly
- **WHEN** a stored login is rejected and the contributor completes provider sign-in
- **THEN** the profile uses the new login and is reported as signed in

#### Scenario: Contributor cannot sign in to the provider account
- **WHEN** the contributor declines the sign-in or has no access to that account
- **THEN** setup says that an administrator must save a fresh login and continues with the other profiles

#### Scenario: Contributor moves to a new workstation
- **WHEN** the stored login is older than the one last used on another workstation and the provider rejects it
- **THEN** setup follows the same fallback and does not report the profile as restored

### Requirement: A rejected login can be replaced on a rerun
On a rerun, setup MUST check logins that this route installed. If the provider rejects one, setup MUST offer to replace it with a newer version from the broker or a provider sign-in, after confirmation for that profile. Credentials that this route did not install MUST NOT be checked or replaced.

#### Scenario: Administrator saved a fresh login
- **WHEN** a login installed by this route is rejected and the broker has a newer version
- **THEN** setup offers that version and keeps the old file until the new one is installed

#### Scenario: Login was not installed by this route
- **WHEN** a personal or manually restored login exists
- **THEN** setup keeps it unchanged

### Requirement: Ended grants are handled on a rerun
When a profile installed by this route is no longer in the contributor's active grant, setup MUST remove it from its managed record, stop requesting it and tell the user. It MUST NOT delete the local login without confirmation.

#### Scenario: One profile was removed from the grant
- **WHEN** a contributor reruns setup after an administrator removed one profile
- **THEN** setup reports that access has ended, does not request it and offers to delete the local login

### Requirement: Results are clear and secret-safe
Setup SHALL report every requested profile as restored, signed in, kept, sign-in needed, not checked, no access or failed. Access denied by the broker MUST be distinguished from every other failure. Output and logs MUST NOT contain credentials, tokens or decoded claims.

#### Scenario: Some profiles are denied
- **WHEN** the broker releases one requested profile and denies another
- **THEN** setup keeps the restored profile, identifies the denied profile and explains how to retry

#### Scenario: Setup is run again
- **WHEN** a contributor reruns the route after a partial result
- **THEN** working credentials are kept, and only missing or rejected ones are offered again

### Requirement: Failures identify the blocked step
Setup MUST distinguish a failed company sign-in, an account that is not linked, a missing grant, an unavailable broker, a denied profile, a stored login that is not ready and a login that the provider rejects.

#### Scenario: Grant ends during setup
- **WHEN** a grant is removed after the profile list was shown
- **THEN** the broker refuses the release and setup reports no access for that profile
