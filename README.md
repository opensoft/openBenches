# workBenches

Release tracking starts at **v1.5.0**. Run `./setup.sh --version` to identify
this checkout. See [the release process](docs/releases.md) for source freezes,
immutable release tags, pinned installations, and validation requirements.

## Install the stable release

Install [OpenBenches v1.6.1](https://github.com/opensoft/openBenches/releases/tag/v1.6.1)
from a Linux terminal with Git and curl. On Windows, use an Ubuntu WSL 2
terminal rather than PowerShell.

```bash
curl -fsSL https://raw.githubusercontent.com/opensoft/openBenches/v1.6.1/bootstrap.sh \
  -o openbenches-bootstrap.sh &&
bash openbenches-bootstrap.sh --branch v1.6.1 \
  --directory "$HOME/Projects/openBenches-v1.6.1" --setup
```

This launches setup from the `v1.6.1` tag in `~/Projects/openBenches-v1.6.1`.
The versioned directory keeps the release separate from development checkouts.
Company sign-in is optional. See [Development (main)](#development-main) if you
want to work on the repository instead.

## Project command

Generic project creation now lives in
[openRepoProject](https://github.com/opensoft/openRepoProject). workBenches
installs its `project` executable during setup and command installation:

```sh
python3 scripts/setup-project-command.py
project benches
project new MyApp --bench flutterBench --type flutter --dry-run
project status MyApp
project doctor MyApp
project update MyApp
```

`onp NAME [PARENT]` and `scripts/new-project.sh NAME [PARENT]` forward to
`project new` and accept its flags. The forwarders resolve the directory chosen
by command installation (including `/usr/local/bin`) and execute only a
`project` whose ownership marker and digest verify. Bench-specific generators
remain owned by their bench repositories. The creation list excludes update
scripts and reports configured scripts that are not installed.

`config/openrepoproject-pin.json` identifies an exact source commit and executable
SHA-256. The PATH-facing `project` command is a verifier launcher; the pinned
upstream executable is stored separately as `.workbenches-project.payload`, so
normal direct invocations perform the same ownership and digest check as legacy
forwarders. The launcher embeds the pinned source identity, not checkout or pin
file paths; it uses `WORKBENCHES_ROOT` or the local discovery marker only after
the executable payload verifies. The installer tries the authenticated GitHub API before raw download,
verifies bytes before replacing anything, journals publication so an
interrupted upgrade can resume, and rolls back ordinary partial multi-file
replacement failures. A persistent per-directory lock serializes installation,
removal, status, and legacy snapshot capture; launchers release it before
running the verified private snapshot so delegated setup operations can acquire
the writer lock. A failed download/digest
check preserves the existing executable. A symlink, directory,
read-only target, or unrelated existing `project` command refuses. After
reviewing a name collision, use `--replace-existing` to take ownership;
uninstall removes only an artifact whose ownership record and digest agree.
The user-writable PATH entry is not itself an integrity root: status and legacy
forwarders authenticate it against the installer template, while protection
against hostile same-user replacement before direct execution depends on host
filesystem permissions.
Python 3.10+ is required; YAML inspection needs PyYAML, available in the
development bench.

Use `--source /path/to/openRepoProject/project` for offline installation of the
same pinned bytes, `--bin-dir PATH` for another command directory, or
`WORKBENCHES_SKIP_PROJECT_COMMAND=1` to skip. The installer records this checkout
in the host-local `.workbenches-path` beside the command and records the selected
command directory in `~/.config/workbenches/project-bin`. Checkout legacy
entrypoints use that verified pointer when the custom directory is no longer on
`PATH`; `WORKBENCHES_ROOT` overrides checkout discovery at runtime.

When advancing the pin, first copy the current `commit` and `sha256` pair into
the `trusted_previous` array. Then publish the tested source commit, obtain
`project` from that commit, compute its SHA-256, and update the top-level
`commit` and `sha256` fields in the same change. Retain each previous pair only
for the upgrade window in which an existing installer-owned payload must be
recognized. If the source PR will squash-merge, re-pin to the resulting main
commit before landing the workBenches integration. Never adjust a digest to
accept drift.

Offline integration tests: `python3 devcontainer.test/test-project-command.py`
inside a Python workBench. Command behavior and migration notes live in
openRepoProject's README and `docs/migration-review.md`.

A layered Docker-based development environment system. Each "bench" is a self-contained devcontainer for a specific tech stack (Flutter, Java, .NET, Python, Frappe, C++, etc.) built on shared base images.

## Quick Start

### Development (main)

On the v1.6 development branch, setup adds a third **Profiles** page (**G**):
personal email and verified GitHub linking, then any number of company profiles
with separate organization sign-ins. See [Profiles onboarding](docs/profiles.md).
This feature is outside the v1.5 release scope.

These commands follow `main`. For a frozen installation,
[install the stable release](#install-the-stable-release) above.

On a new workstation, install Git and download the standalone bootstrap.

```bash
curl -fsSL https://raw.githubusercontent.com/opensoft/openBenches/main/bootstrap.sh -o workbenches-bootstrap.sh
bash workbenches-bootstrap.sh --setup
```

Bootstrap clones to `~/Projects/openBenches`. Use `--directory PATH` to choose
another location, or omit `--setup` to clone without running setup. It prefers
SSH when your existing SSH configuration or agent can access the repository;
otherwise it falls back to HTTPS. SSH probes are noninteractive and require a
trusted host key, so a fresh workstation can download public repositories
without a GitHub login, token, or SSH key. Private repositories still require
authorized SSH access or HTTPS credentials.

The setup TUI, registry clones, and Wave installer use the same transport
selection. Existing checkout remotes and global Git/SSH settings are preserved.
Public bench URLs in the catalog and `.gitmodules` use HTTPS for compatibility
with ordinary Git commands. To initialize all pinned submodules with SSH
preference and HTTPS fallback, run `bash bootstrap.sh --submodules "$PWD"`.

From an existing checkout:

```bash
./setup.sh
```

This single command:

1. Identifies the OS and checks required Docker access, Windows/WSL 2 readiness, and common dependencies. Missing requirements open a guided setup screen before component selection.
2. Opens the TUI to select benches, AI assistants, and tools. Press **P** for **Requirements**, or **G** for **Profiles**, including personal/company identities and AI credential setup. An empty component selection finishes without component installs or image builds.
3. Enter applies the selected changes immediately, with a compact install/update summary. Q cancels and an empty selection exits.
4. Checks Node/npm only for selected tools that require them. A system-owned npm location falls back to `~/.local`, with PATH configured for new terminals.
5. Installs AI tools without requiring sign-in. Open **Profiles** to configure identity-specific AI accounts or select **AI accounts** for existing account setup, using direct sign-in or guided vault recovery. Existing profiles and credentials are preserved. Organization sign-in is optional; Keycloak login requires organization-provided settings.
6. Configures host shell settings only when **Shell setup** is selected. **Org workspace** explicitly initializes the workspace repository, after installing its pinned estate-command dependencies.
7. Installs selected tools and builds only selected bench dependencies. Wave widgets and VPN setup follow the selected tools.

After setup, open any bench in VS Code → "Reopen in Container" to start developing.

### Re-running setup.sh

Installed items show their status and default to no changes. Space selects an install/update and pressing it again undoes the selection. D selects removal and pressing it again undoes removal. Only explicit selections are applied; an unchanged selection exits without host setup or builds. Bench checkout deletion requires a focused confirmation and refuses local changes, untracked/ignored files, local-only commits, or use by a running container. Docker images, volumes, and credentials are preserved. For selected bench installs or organization workspace setup, the estate commands (`openRepoShape`, `openRepoTools`, `park`, `resume`, `status` and the five lane tools) are checked against workBenches' pin and are re-placed only when a host copy differs from it. The optional workspace repository step does nothing at all once you have one: it is a file test on `~/.agents/workspace.yaml`, so that step skips an existing workspace without asking questions or contacting the network.

## Docker Image Layers

```
Layer 0: workbench-base:latest          — Ubuntu 24.04 + git, zsh, curl, shared AI CLIs, bun
  ├─ Layer 1a: dev-bench-base:latest    — Python, Node.js LTS, npm, dev tools, OpenSpec, spec-kit, testing tools, Playwright Chromium
  │    ├─ Layer 2: cpp-bench:latest     — GCC, CMake, vcpkg
  │    ├─ Layer 2: dotnet-bench:latest  — .NET SDK 8/9
  │    ├─ Layer 2: flutter-bench:latest — Flutter SDK, Dart, Android tools
  │    ├─ Layer 2: frappe-bench:latest  — MariaDB client, Redis, Nginx, bench CLI (Node.js 20)
  │    ├─ Layer 2: java-bench:latest    — OpenJDK 25, Maven, Gradle, Spring CLI
  │    ├─ Layer 2: php-bench:latest     — PHP 8.3, Composer, PHPUnit, Xdebug
  │    ├─ Layer 2: py-bench:latest      — Python dev tools (thin layer on 1a)
  │    └─ Layer 2: go-bench:latest      — Go toolchain
  ├─ Layer 1b: sys-bench-base:latest    — Kubernetes, Terraform, cloud CLIs
  │    └─ Layer 2: cloud-bench:latest   — Cloud admin tools
  └─ Layer 1c: bio-bench-base:latest    — Miniconda, Node.js, bioinformatics base
       ├─ Layer 2: gentec-bench:latest  — BaseSpace CLI, bcftools, samtools, nextflow
       └─ Layer 2: sim-bench:latest     — ESMFold, AlphaFold, molecular dynamics
```

**Layer 3 (`:<username>`)**: A thin user-personalization layer built on any Layer 2 image. Creates your user (matching host UID/GID) and copies shell configs from `/etc/skel`. Tagged as `<bench>:<username>` (e.g., `java-bench:brett`).

### Grok in shared images

The shared base installs the Grok executable in `/opt/grok/bin`. If an older parent links Grok to a private download under `/root`, the developer build republishes that binary without fetching a replacement. Both builds run `grok --version` as UID 1000. The installer preserves existing commands that use Grok’s optional alias names.

Run `bash devcontainer.test/test-grok-install.sh` to exercise the installer, the fallback and the older image layout in an isolated Docker build.

### Developer build downloads

Corepack and the testing-tools installer retry interrupted downloads up to three times with delays of 2, 4 and 8 seconds. One timeout covers the command and its retries. For testing tools, `COMMAND_TIMEOUT` defaults to 300 seconds. Artillery and Snyk use `LARGE_NPM_TIMEOUT`, then an explicit `COMMAND_TIMEOUT`, then 1,200 seconds. The Chromium install keeps its 900-second limit.

### Developer specification tools

The developer base installs OpenSpec 2.5.0 from npm and Spec Kit 1.5.1 from PyPI. The image build checks both commands and fails if either returns an unexpected version. Keep the optional developer installer in `devBenches/base-image/install-ai-clis.sh` aligned with the image. Update the package pins, command checks and `devBenches/devcontainer.test/test-spec-toolchain.sh` together.

Run the smoke test as the bench user from the repository root in a rebuilt developer bench.

```bash
bash devBenches/devcontainer.test/test-spec-toolchain.sh
```

The factory's governed OpenSpec validator uses its own package and lockfile. Qualify changes to that contract separately. Existing projects retain their own templates and extensions.

### Image Naming

| Tag | Purpose | Example |
|-----|---------|--------|
| `:latest` | Layer 2, user-agnostic bench tools | `java-bench:latest` |
| `:<username>` | Layer 3, user-personalized | `java-bench:brett` |
| `<project>-<service>:latest` | Docker-compose built (bioBenches) | `sim-bench-gene_bench:latest` |

Family base images use the canonical kebab-case repos `dev-bench-base`, `sys-bench-base`, and `bio-bench-base`. Legacy local aliases `devbench-base`, `sysbench-base`, and `biobench-base` are still tagged during the migration window.

### Building Layer 3

Built automatically by `ensure-layer3.sh` (called from devcontainer `initializeCommand`) or manually:

```bash
bash scripts/ensure-layer3.sh --base java-bench:latest
```

### Cascade Rebuild Verification

To refresh all user-agnostic layers and verify the rebuilt bench images:

```bash
scripts/update-and-rebuild.sh --all --cascade --no-cache --user brett
```

The cascade verification probes the required shared CLI commands in every
rebuilt Layer 2 `:latest` image and reports the state of the related Layer 3
`:<user>` image. It does not create, replace, or restart a Layer 3 image or a
running bench. Add `--write-manifest` only when a durable version snapshot at
`config/version-manifest.json` is required; ordinary verification leaves the
checkout unchanged.

## setup.sh Flow

```
setup.sh
  ├── Immediate TUI with yellow Loading… states
  ├── Background OS / WSL 2 + Docker + Tools checks (containerized Python/jq/Git/curl)
  │     └── Results update live; missing requirements offer Install / Start
  ├── Optional Vault Up: credential-access tools; provider sign-in when needed
  ├── Component TUI: Benches | AI Assistants | Tools | Requirements (P)
  │     └── Enter applies; Q/EOF cancels; empty Enter finishes
  ├── Compact selected-change summary + selected Node/npm prerequisites
  ├── Reuse existing profiles; preserve host shell settings
  ├── Selected bench dependencies: shared commands → Layer 0 → family Layer 1
  ├── Install/update selected components
  ├── Optional Shell setup / Org workspace
  ├── Optional openBenches account: sign in with your organization in a browser
  ├── Optional AI accounts: profiles, direct login or confirmed vault recovery
  └── Summary + authentication pending where applicable + log path
```

Docker verification runs before host installers and credential onboarding.
Missing Docker prompts for installation in an interactive terminal; supported
Linux package managers include apt, dnf, apk and Arch/Omarchy pacman. Local
passwords are entered into sudo. A stopped local system Docker service can be
started with the user's agreement. Declining, cancellation, installation
failure or inaccessible Docker stops setup before later steps. Remote/rootless
contexts use their configured daemon and local access policy.
See [Workstation requirements and optional accounts](docs/setup-requirements.md)
for Windows guidance and organization Keycloak configuration.

Your host's `openRepoShape`, `openRepoTools`, `park`, `resume`, `status`, `lane`, `lanes`, `lane-handoff`, `lane-rename`, `lanes-edit.sh`, `lane-start`, `lane-end`, `link-estates`, `repos.tsv`, `claude-current` and `claude-restart-check` come from workBenches' own pin (`devBenches/base-image/upstream-pin.yaml`). `setup.sh` places them from the vendored copies in `devBenches/base-image/files/openreposhape/` and `devBenches/base-image/files/openrepotools/`, and re-places them whenever a host copy differs from the pin, in either direction — behind, ahead, or hand-edited. To move them to a new upstream commit, move the pin with `update-upstream.py apply` and re-run `setup.sh`; do not edit the vendored files or the installed commands directly. The step refuses to run over a symlinked, non-regular, or read-only target, and verifies the fifteen placed openRepoTools files (and openRepoShape's own) against the vendored copies before it reports success. It also holds `openRepoShape` on the release the pin names, the way the dev-bench image holds its own: the install writes the pin's `openreposhape` commit to `openRepoShape.ref` beside the placed command (`${OPENREPOSHAPE_BIN_DIR:-~/.local/bin}/openRepoShape.ref`), fetching nothing to do it, so the command fetches `setup.sh` and clones the standard at that commit instead of following openRepoShape's `main`, and `openRepoShape --version` prints it. A record already there — left by the one-line installer, by an earlier run of this step, or by a stray `OPENREPOSHAPE_RECORD_REF=1` in your shell — is replaced, never removed, and this step does not read `OPENREPOSHAPE_RECORD_REF` or `OPENREPOSHAPE_REF` from your shell; it refuses a symlinked, non-regular or unreadable record, and refuses to report success unless the record holds the pin's commit. Set `WORKBENCHES_SKIP_ESTATE_COMMANDS=1` to skip this step.

## Your Workspace Repository

When **Org workspace** is selected, setup installs the estate commands and runs `openRepoTools wip init` — the fourth link in the onboarding chain of lane-collision-protocol Amendment 9(e):

```text
gh repo clone opensoft/openBenches && cd openBenches && ./setup.sh   # the host, and the estate commands
openRepoTools --install                            # (setup.sh already did this for you)
openRepoTools wip init                             # your workspace repository
pclaude <profile>
lane-start <repo> <n>
```

`pclaude <profile>` starts a profile session without a lane. It exports `CLAUDE_NO_LANE=1` so the prompt name guard skips that process. Use `lclaude <profile>` to start or resume a lane; `pclaude --lane <repo>-<n> <profile>` remains supported. An explicit lane request clears an inherited no-lane marker, while explicit `--no-lane` wins over lane options. The hook stays installed in shared profile settings so concurrent lane sessions receive enforcement.

The workspace repository (`<org>/<login>-wip`) holds your lane register, your handoffs and your workspace manifests. It holds **no code**: the lane tooling is installed from `opensoft/openRepoTools`.

**`openRepoTools --install` is the single writer of everything it places** (lane-collision-protocol Amendment 9(b), adoption act 4b). It places fifteen files into `${OPENREPOTOOLS_BIN_DIR:-~/.local/bin}` at 755 — `openRepoTools`, `park`, `resume`, `status`, `lane`, `lanes`, `lane-handoff`, `lane-rename`, `lanes-edit.sh`, `lane-start`, `lane-end`, `link-estates`, the shipped alias table `repos.tsv`, and the two Claude Code launch commands `claude-current` and `claude-restart-check` — plus fourteen artifacts that are not in that directory: the `handoff`, `lane-swap` and `restart` skills and the `handoff`, `ctx` and `swap` command files, each at `${CLAUDE_PROFILES_HOME:-~/.claude-profiles}/shared/skills/<name>/SKILL.md` (or `.../shared/commands/<name>.md`), and a copy of each at `~/.claude/skills/<name>/SKILL.md` (or `~/.claude/commands/<name>.md`) for a bare `claude` outside the launcher, plus two merged entries in `~/.claude/settings.json` — the `SessionStart` entry and lane-collision-protocol Amendment 12's `UserPromptSubmit` name guard. **Those counts are not blindly trusted forever:** `scripts/setup-estate-commands.sh` keeps its own `TOOLS_FILES`, `SKILL_NAMES` and `COMMAND_NAMES` — hand-kept mirrors of the pinned shim's `INSTALLABLES`, `SKILLS` and `COMMANDS` arrays, since there is no `--list-installables` to generate them from — but checks each one against the shim's own array before installing anything (`check_shim_list`, Copilot's review of workBenches#91), so a shim that grew past what this script lists refuses the whole install rather than silently installing the new file with no preflight or verification. Nothing else in this repository writes any of those twenty-nine: `scripts/setup-claude-profiles.sh` used to install the skill and ensure that hook entry, and adoption act 4b deleted both. The one `SessionStart` ensure that is NOT `--install`'s is the launcher's own, in each *profile's* `settings.json` — a different file for a different run. That merge refuses — placing nothing at all, exit 2, bin directory untouched — on one condition only: a `SessionStart` entry that itself runs `session-start` under a different command string, which is a second program running the same hook verb and would fire it twice (R-A9-8, narrowed from `lanes-edit.sh` to the verb by R-A9-14). An unrelated `SessionStart` entry is merged beside it and the install exits 0.

**Where the code that `openRepoTools --install` places lives depends on the shape of `opensoft/openRepoTools`.** In the single-repository shape it is in `opensoft/openRepoTools` itself, with the `openRepoTools` installer at its root. In the three-repository shape (an assembly root with a spec leg and a code leg, as `opensoft/openRepoShape` defines it) `opensoft/openRepoTools` is the assembly: the code is in the code leg, `opensoft/openRepoTools-code`, which the assembly mounts at `code/`, and the assembly's root `openRepoTools` runs the installer that leg carries.

**This step asks you nothing.** The login comes from `gh api user -q .login`, lowercased; the organisation is your home organisation (`opensoft` in this estate). There is no prompt in it in any path — where nothing can be derived it prints the one command that fixes that (`gh auth login`) and continues rather than asking you for what it could not read.

**It does nothing on a host that already has one.** `~/.agents/workspace.yaml` naming a repository and a checkout of it is the whole of the idempotence, and it is a file test, not a network call. Re-run `./setup.sh` as often as you like.

**It never fails setup.** `setup.sh` treats it as best-effort, exactly as it treats the estate command step above it. Run directly, `scripts/setup-workspace-repo.sh` exits `0` (done, or already done, or degraded and printed), `1` (`openRepoTools wip init` itself ran and refused — its own output above says why), or `2` (nothing was attempted: either no openRepoTools is installed, or a precondition `wip init` would refuse on — no `gh`, an unauthenticated `gh`, or a login that cannot form `<login>-wip` — is already known here and named instead of relayed from a doomed call).

**Two things it cannot do for you, and says so rather than attempting.** Where your account cannot create a repository in the organisation, `wip init` prints the exact `gh repo create` and the team-permission `gh api --method PUT` for an administrator; and a newly created workspace repository must be excluded from the organisation's PR-only ruleset before the lane register can be written at all. Both are administrator acts. This step never captures or summarises that output — it relays every byte of it to your terminal. Because that block can still scroll off screen under the headers that follow it, a non-zero exit here also leaves `$AGENT_PROTOCOL_ROOT/.workspace-step-needs-attention` behind; `setup.sh`'s own SETUP COMPLETE summary checks for it and points back at this step's slice of the log, and a later clean run removes it.

**`wip init` is live from the pin this repository carries.** It arrived with Amendment 9's adoption act 3 in `opensoft/openRepoTools`, and adoption act 4b moved the pin to it. Against an `openRepoTools` that does not carry the subcommand the step still degrades rather than failing: it prints what you would run and continues, and capability is read from `openRepoTools --help`, never from an exit code.

| Variable | Effect |
|----------|--------|
| `WORKBENCHES_SKIP_WORKSPACE_REPO=1` | Skip this step entirely |
| `WORKBENCHES_WORKSPACE_ORG=<org>` | The organisation (default: `opensoft`); passed through to `wip init` |
| `AGENT_PROTOCOL_ROOT=<dir>` | Where `workspace.yaml` lives (default: `~/.agents`) |

Tests: `devcontainer.test/test-setup-workspace-repo.sh` (110 checks; fakes `openRepoTools` and `gh`, and also runs the real vendored `openRepoTools` to prove the degradation is live). Wired into CI in `.github/workflows/speckit-git-bash.yml`, alongside the sibling estate-commands suite.

## Wave Terminal Widgets

`setup.sh` checks the Wave widgets when Wave Terminal is already installed and
syncs bench launch widgets with the verified installed runtimes after setup.
Setup updates the managed shortcuts and preserves other Wave settings. If it
detects that Wave saved changes during the sync, rerun setup to retry. Publication
never replaces a newly saved file: displaced originals are retained in a private
`.openbenches-settings-backup.*` directory beside the settings, and its path is
reported. Keep that backup if a conflict needs manual reconciliation; it can also
contain a late save from an editor that held the original file open.

Widget templates come from `opensoft/Install-Wave-Terminal`. Setup prefers a sibling
`../Install-Wave-Terminal` checkout when present, then falls back to cloning it
into `~/.cache/workbenches/Install-Wave-Terminal`.

Available widgets are listed below. Bench widgets appear once their runtimes are installed.

| Widget | Behavior |
|--------|----------|
| `terminal` | Opens the local shell or configured WSL connection in Wave's built-in terminal |
| `projects` | Opens the Wave files view at `$HOME/projects` on that connection |
| `pyBench` | Starts or repairs `py-bench`, then opens an interactive shell |
| `flutterBench` | Starts or repairs `flutter-bench`, then opens an interactive shell |
| `C++Bench` | Starts or repairs `cpp-bench`, then opens an interactive shell |
| `rustBench` | Starts or repairs `rust-bench`, then opens an interactive shell |
| `cloudBench` | Starts or repairs `cloud-bench`, then opens an interactive shell |

Opening a widget never recreates an already-running bench when mount
requirements drift. The launcher warns and preserves the live container. Use
`scripts/wave-container-shell.sh --repair <bench>` only when it is safe to
recreate that container; stopped containers with missing mounts are repaired
automatically.

First-run setup offers consent-based work and personal AI profile onboarding,
including GitHub credential-registry discovery and a local manual fallback.
See [Shared AI provider profiles](docs/multi-provider-profiles.md).
Interactive profile setup asks whether AI tokens or profile credentials are in
a vault and supports selecting Azure Key Vault, Bitwarden/Vaultwarden, and
1Password. Recovery uses temporary containers and approved mappings; see
[Credential recovery](docs/credential-recovery.md) for supported login methods.

For common and per-option credential requirements, password-manager integrations
and the broader recovery roadmap, see
[Credentials for installation and recovery](docs/setup-credential-requirements.md).
Preview selected requirements without reading secrets:
`python3 scripts/plan-setup-credentials.py --option dotNetBench --option codex_cli`.
Multi-account Claude details remain in
[Claude multi-account profiles](docs/claude-multi-account-profiles.md).
OpenCode users who switch between OpenAI ChatGPT accounts while retaining the
same project sessions should read
[OpenCode multi-account OpenAI profiles](docs/opencode-openai-multi-account-profiles.md).
The cross-provider ownership and composition model is documented in
[AI credential ownership and profile composition](docs/ai-credential-ownership.md).

On WSL, the connection defaults to the current distro. When the distro name is
unavailable, it falls back to `wsl://Ubuntu-24.04`. Native Linux/macOS use the
local connection instead. The projects widget defaults
to `$HOME/projects`. Override them with `WAVE_WSL_CONNECTION` and
`WAVE_PROJECTS_ROOT`. New widgets use font size `16` by default. Override it with
`WAVE_WIDGET_FONT_SIZE`. Set `WORKBENCHES_SKIP_WAVE_WIDGETS=1` to skip this
step.

### Bench Processing Logic

| State | Action |
|-------|--------|
| Installed images/container | Space selects an update; leaving it unchecked keeps it |
| Base bench image only, missing user runtime | Shows `image only`; Space completes setup, D removes the cached image |
| Checkout only, missing runtime | Shows `needs setup`; Space runs bench setup |
| Not installed | Space selects cloning and installation |
| Selected uninstall | D removes the selected runtime and verifies its absence |
| Docker inventory unavailable | Shows `needs docker`; install/removal selections verify Docker before applying |
| Different checkout/runtime ownership | Shows `needs check`; restore the expected checkout and refresh |

Run `./setup.sh` again to manage installed components. Use **Space** to select
or undo an install/update, **D** to select or undo an uninstall, **R** to
refresh the installed state, **Enter** to apply, and **Q** to cancel.

Bench uninstall stops/removes only the selected bench's containers and removes
its `latest` and current-user image tags. The checkout, local work, mounted
projects, credentials, volumes, and shared base images remain available.
The source checkout then shows `needs setup` and can be installed again.

Host-tool removal uses the recognized native, npm, uv, Linux package, or Windows
WinGet installation method. It preserves account/profile data and verifies
that the tool is gone. An unknown installation or failed removal reports a
failure with an actionable message. Saved terminal settings alone are not
evidence that the terminal application is installed. Setup verifies required
Docker access before selection, including host-only removal; removal does not
install/update Node.js.

Shell setup, Org workspace, and AI accounts are configuration actions; they can
be configured again without deleting shell settings, workspaces, or credentials.

## Directory Structure

```
openBenches/
├── setup.sh                    ← Main entry point
├── base-image/                 ← Layer 0: workbench-base Dockerfile
├── user-layer/                 ← Layer 3: User personalization Dockerfile
├── config/
│   └── bench-config.json       ← Bench registry (URLs, paths, descriptions)
├── scripts/
│   ├── interactive-setup.sh    ← Bash TUI for bench/tool selection
│   ├── ensure-layer3.sh        ← Build Layer 3 user image if needed
│   ├── setup-vpn.sh            ← VPN client checks and 0dcloud MTU patch
│   ├── setup-shell.sh          ← Shell environment (zsh, p10k, plugins)
│   └── setup-ui/               ← OpenTUI TypeScript TUI (disabled, needs Bun upgrade)
├── devBenches/
│   ├── base-image/             ← Layer 1a: dev-bench-base Dockerfile
│   ├── cppBench/               ← C++ bench (opensoft/cppBench)
│   ├── dotNetBench/            ← .NET bench (opensoft/dotNetBench)
│   ├── flutterBench/           ← Flutter bench (opensoft/flutterBench)
│   ├── frappeBench/            ← Frappe/ERPNext bench (opensoft/frappeBench)
│   ├── goBench/                ← Go bench (opensoft/goBench)
│   ├── javaBench/              ← Java bench (opensoft/javaBench)
│   ├── phpBench/               ← PHP bench (opensoft/phpBench)
│   └── pyBench/                ← Python bench (opensoft/pyBench)
├── sysBenches/
│   ├── base-image/             ← Layer 1b: sys-bench-base Dockerfile
│   ├── cloudBench/             ← Cloud admin bench (opensoft/cloudBench)
│   └── opsBench/               ← Ops bench (deployment, CI/CD, security)
├── bioBenches/
│   ├── base-image/             ← Layer 1c: bio-bench-base Dockerfile
│   ├── gentecBench/            ← Genetics/genomics bench (opensoft/gentecBench)
│   └── simBench/               ← Molecular simulation bench (opensoft/simBench)
├── logs/                       ← Setup logs (gitignored)
└── docs/
    ├── amnezia-vpn-architecture.md
    ├── setup-input-troubleshooting.md
    └── vpn-setup.md
```

## VPN Setup

`setup.sh` offers VPN setup from the TUI Tools column. Users can select
**AmneziaVPN** and **0dcloud VPN** independently; selecting 0dcloud also patches
the 0dcloud TUN MTU/GSO settings to `1400` to avoid large Git pack transfer
stalls on routed hotel/VPN networks.

See `docs/vpn-setup.md` for manual install steps, 0dcloud routing guidance, and
troubleshooting commands.

## OpenSoft Azure

See `docs/opensoft-aks-prod-test-plan.md` for the AKS production-candidate test
plan, including the current PlanA1 node-pool shape, costs, validation findings,
and build/test/destroy loop. See `docs/nopcommerce-aks-install-research.md` for
the nopCommerce-on-AKS install research, including SQL connectivity, Redis, Blob
storage, and disk strategy. See `docs/opensoft-nopcommerce-dr-runbook.md` for
the cross-tenant disaster-recovery test plan, and
`docs/opensoft-nopcommerce-backup-system-design.md` for the backup system that
feeds that restore.

## Bench Configuration

Benches are registered in `config/bench-config.json`:

```json
{
  "benches": {
    "flutterBench": {
      "url": "git@github.com:opensoft/flutterBench.git",
      "path": "devBenches/flutterBench",
      "description": "Flutter/Dart development environment and tools"
    }
  }
}
```

Each bench repo typically contains:
- `Dockerfile.layer2` — Bench-specific Docker image
- `setup.sh` — Setup script (builds image, starts container)
- `scripts/build-layer.sh` or `build-layer.sh` — Full bench build (Layer 2 + Layer 3)
- `scripts/build-layer2.sh` or `build-layer2.sh` — Layer 2 only
- `.devcontainer/` or `devcontainer.example/` — VS Code devcontainer config

## AI Coding Tools

Installed and updated via the setup TUI:

| Tool | Install Method | Auth |
|------|---------------|------|
| Claude Code CLI | Native installer | `claude login` |
| GitHub Copilot CLI | npm | `copilot auth login` |
| OpenAI Codex CLI | npm | `OPENAI_API_KEY`, `codex login`, or isolated `pcodex PROFILE` logins |
| Google Gemini CLI | npm | Google login or isolated `pgemini PROFILE` login |
| Grok Build | Native installer | Isolated `pgrok PROFILE` login |
| OpenCode CLI with Z.AI GLM | Manual | Isolated `pglm PROFILE` Z.AI Coding Plan key |
| spec-kit | uv (pip) | None |
| OpenSpec | npm | None |

npm global packages install to `~/.npm-global` (no sudo required).

## Workstation Tools

The TUI Tools column includes editor, terminal, and local agent tooling:

| Tool | Install Method | Notes |
|------|---------------|-------|
| Visual Studio Code | Windows/WSL winget, Linux/manual fallback | Dev Containers and WSL extension checks |
| Warp Terminal | Windows/WSL winget, Linux/manual fallback | Windows terminal |
| Wave Terminal | Windows/WSL winget, Linux/manual fallback | AI terminal |
| Pi Terminal | Windows and WSL/Linux npm | `npm install -g --ignore-scripts @earendil-works/pi-coding-agent`; use isolated `ppi PROFILE` or standard `pi` |
| OpenCode Desktop | Opt-in Windows Desktop installer and per-user Windows logon tasks | Claude and OpenAI profiles on `127.0.0.1:4096` and `127.0.0.1:4097` |
| AmneziaVPN | Windows/WSL winget | Amnezia/AmneziaWG client access |
| 0dcloud VPN | local installer/manual + local patch | 0dcloud detection and MTU fix |

On a Windows workstation running setup from WSL, the TUI calls
`scripts/setup-windows-tools.sh` so Windows apps are installed into Windows
rather than into the Linux distro.

### OpenCode Desktop profiles on Windows

Select **OpenCode Desktop** in the Tools column or run `bash scripts/setup-windows-tools.sh opencode_desktop` from your normal WSL workstation account. **OpenCode CLI** is a separate choice under AI Assistants. Desktop setup reuses compatible installations and keeps the existing `popencode` launcher and login state. It installs Windows logon tasks under the current user and starts both WSL listeners. Each task keeps its profile in the foreground so closing the Ubuntu terminal does not stop it. The tasks start at sign-in and have independent restart policies.

Add the local servers to Desktop once:

| Profile | Desktop address | First-time provider setup |
| --- | --- | --- |
| Claude | `http://127.0.0.1:4096` | Choose Claude Agent. The installer records the selected `CLAUDE_CONFIG_DIR` if set. Otherwise sign in with `CLAUDE_CONFIG_DIR="$HOME/.local/state/opencode-desktop-profiles/claude/.claude" claude auth login`. |
| OpenAI | `http://127.0.0.1:4097` | Use ChatGPT sign-in under Providers. Setup uses the last recorded `popencode` account as the account to sign in with, when available. Set `WORKBENCH_OPENCODE_ACCOUNT` when installing to select another registered account. |

For HTTP Basic authentication, use username `opencode` and the profile-specific `server-password` in `~/.local/state/opencode-desktop-profiles/<profile>/`. Each profile has its own session database and credentials. Existing OmO configuration is read from `~/.omo/omo.jsonc`; a workstation without that file gets the default OmO agent roster. The Claude profile uses the `opus`, `sonnet`, and `haiku` aliases. The OpenAI profile checks for newer stable models in each tier before session creation and applies upgrades when idle.

```bash
python3 ~/.local/lib/workbenches/opencode-desktop/setup_profiles.py health
python3 ~/.local/lib/workbenches/opencode-desktop/setup_profiles.py verify
```

`health` checks the authenticated loopback listeners. After sign-in, `verify` checks model availability and agent bindings without sending inference. Logs are in the corresponding profile directory. To disable future autostart, run `bash scripts/setup-windows-tools.sh --uninstall opencode_desktop`. This preserves the app, current sessions, and provider sign-ins.

## Amnezia Endpoint Wrapper

The shared host-side Amnezia endpoint wrapper lives at
`scripts/amnezia-endpoint`. It fetches the CloudBench-published endpoint
manifest, keeps host-local state under `~/.workbenches/amnezia-endpoint/`,
selects usable VPN endpoints, and can patch exported WireGuard/Amnezia-style
configs.

```bash
scripts/amnezia-endpoint list
scripts/amnezia-endpoint select --strategy round-robin --format env
scripts/amnezia-endpoint patch --config ~/vpn/amnezia.conf
```

See `docs/amnezia-endpoint-wrapper.md` for the full workflow.

For GL.iNet/LuCI router setup, see `docs/glinet-luci-amnezia-router.md`.

Server-side Amnezia rebuild and operations docs are owned by the cloudBench
submodule:

```text
sysBenches/cloudBench/docs/amnezia-server-rebuild.md
sysBenches/cloudBench/docs/amnezia-server-runbook.md
```

## Logging

- Logs written to `logs/setup-YYYYMMDD-HHMMSS.log`
- Section headers: `[SHELL SETUP]`, `[DOCKER CHECK]`, `[LAYER 0 BUILD]`, `[INTERACTIVE SETUP]`, `[LAYER 1 BUILDS]`
- Last 10 logs kept, older auto-cleaned
- `interactive-setup.sh` writes its own detailed log with per-bench status

## Known Issues

- **frappeBench**: Requires Node.js 20 (not 24). Dockerfile.layer2 pins it via nodesource. Uses `COREPACK_HOME=/tmp/corepack` during build to avoid permission errors.
- **OpenTUI**: TypeScript TUI (`scripts/setup-ui/`) disabled due to Bun 1.3.5 compatibility and keyboard bugs. Bash TUI used instead. See `docs/setup-input-troubleshooting.md`.
- **WSL Enter key**: Bash TUI handles `\r`, `\n`, and empty string for Enter detection.

## Repositories

| Bench | Repository |
|-------|----------|
| openBenches (this repo) | [opensoft/openBenches](https://github.com/opensoft/openBenches) |
| cloudBench | [opensoft/cloudBench](https://github.com/opensoft/cloudBench) |
| cppBench | [opensoft/cppBench](https://github.com/opensoft/cppBench) |
| dotNetBench | [opensoft/dotNetBench](https://github.com/opensoft/dotNetBench) |
| flutterBench | [opensoft/flutterBench](https://github.com/opensoft/flutterBench) |
| frappeBench | [opensoft/frappeBench](https://github.com/opensoft/frappeBench) |
| goBench | [opensoft/goBench](https://github.com/opensoft/goBench) |
| javaBench | [opensoft/javaBench](https://github.com/opensoft/javaBench) |
| phpBench | [opensoft/phpBench](https://github.com/opensoft/phpBench) |
| pyBench | [opensoft/pyBench](https://github.com/opensoft/pyBench) |
| gentecBench | [opensoft/gentecBench](https://github.com/opensoft/gentecBench) |
| simBench | [opensoft/simBench](https://github.com/opensoft/simBench) |

For existing cloudBench checkouts and historical release pins, see the
[cloudBench source transition](docs/cloudbench-source-transition.md).

### Faster workstation setup

New Compose benches are created with the shared Wave mounts and must pass an
ordinary launch check before setup reports them ready. Existing running benches
are preserved; stop them before applying setup changes or use Wave's explicit
repair command when appropriate.

Select **AI accounts** to open account setup after installation. At the authentication route prompt, use `2B` for Bitwarden, `2V` for Vaultwarden,
`2P` for 1Password, or `2A` for Azure Key Vault. The compact password-manager flow
uses editable email defaults and infers unambiguous credential formats. Item and
destination confirmation remain explicit. Choose `2` for advanced imports,
multiple vaults, and automation authentication.

Shared base images are reused only when their source fingerprint, platform, and
parent image match. Otherwise setup tries a public release manifest with pinned
image digests, then builds locally if the matching release is unavailable.
Set `WORKBENCHES_BUILD_LOCAL=1` to force local builds. Build spinners show elapsed
time and print the command to follow their log in another terminal.

Maintainers publish the first system/developer images by running **Shared
workstation images** with `workflow_dispatch`. New GHCR packages must be set to
public at their package settings. The workflow checks anonymous access before
publishing its immutable `shared-images-…` release manifest; a private package
cannot become the default download path. The initial release targets
`linux/amd64`; other platforms retain local builds. Publishing never includes
personalized Layer 3 or workstation credentials.

Shared-shell maintenance: [feature 182](specs/182-shell-clarity/plan.md).
