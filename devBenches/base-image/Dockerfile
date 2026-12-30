# syntax=docker/dockerfile:1.7
# Layer 1a: Developer Base Image
# Extends Layer 0 with Python, Node.js LTS, dev tools, and spec CLIs
# Most AI CLIs are inherited from Layer 0 (workbench-base)
# Used by ALL developer benches (Frappe, Flutter, .NET, etc.)
# USER-AGNOSTIC: No user creation — Layer 3 handles user setup

ARG BASE_IMAGE=workbench-base:latest
FROM ${BASE_IMAGE}

# Container version labels
LABEL layer="1"
LABEL layer.name="dev-bench-base"
LABEL layer.version="2.3.2"
LABEL layer.description="Developer base with Python, Node.js LTS, dev tools, Playwright browsers, generic testing tools, and the Omnigent meta-harness (user-agnostic)"

# Everything runs as root
USER root

ARG YARN_VERSION=1.22.22

# Shared Playwright browser cache for all dev benches.
# Using a fixed path avoids per-user installs under ~/.cache/ms-playwright.
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright

# ========================================
# PYTHON & NODE.JS
# ========================================

# Install Python and Node.js
RUN apt-get update && export DEBIAN_FRONTEND=noninteractive \
    && apt-get -y install --no-install-recommends \
    python3 \
    python3-pip \
    python3-dev \
    python3-venv \
    # Add the Node.js 24 repository, the major base-image/Dockerfile pins.
    # NodeSource's floating setup_lts.x moved to Node 26, which ships no
    # Corepack, and the `corepack prepare` step below needs it.
    && curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y nodejs \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Enable Corepack shims (requires root for /usr/bin)
RUN corepack enable || true

# Install Python development tools, and git-filter-repo: openRepoShape's
# adopt-project.py refuses with `filter-repo-missing` when it is not on PATH,
# and does not vendor it, on purpose. 2.47.0 is the version openRepoShape's CI
# and its one-line installer (install.sh) pin (opensoft/workBenches#153).
RUN pip install --break-system-packages \
    black \
    flake8 \
    isort \
    pylint \
    pytest \
    ipython \
    git-filter-repo==2.47.0

# Limit parallel transfers and retry interrupted registry downloads during
# the developer build. Keep the bench user's npm and uv defaults intact.
ARG npm_config_maxsockets=4
ARG npm_config_fetch_retries=5
ARG npm_config_fetch_retry_factor=2
RUN npm install -g \
    husky \
    @commitlint/cli \
    @commitlint/config-conventional \
    @withgraphite/graphite-cli@stable

# ========================================
# DEVELOPER TOOLS SETUP
# ========================================

# Verify Python and pip
RUN python3 --version && pip --version

# uv and most AI CLIs are inherited from Layer 0 (workbench-base)

# ========================================
# SPEC-DRIVEN DEVELOPMENT TOOLS
# ========================================

# Remove any inherited copies so Layer 1a is the clear owner of these tools.
RUN npm uninstall -g @fission-ai/openspec || true \
    && rm -f /usr/bin/openspec /usr/local/bin/openspec \
    && rm -rf /usr/lib/node_modules/@fission-ai/openspec /usr/local/lib/node_modules/@fission-ai/openspec \
    && uv tool uninstall specify-cli || true \
    && env UV_TOOL_BIN_DIR=/usr/local/bin UV_TOOL_DIR=/opt/uv/tools uv tool uninstall specify-cli || true \
    && rm -f /root/.local/bin/specify /usr/local/bin/specify \
    && rm -rf /root/.local/share/uv/tools/specify-cli /opt/uv/tools/specify-cli

ARG UV_CONCURRENT_DOWNLOADS=2
ARG UV_HTTP_RETRIES=10
ARG UV_HTTP_TIMEOUT=120
# Install spec-driven CLIs only in developer benches, not every bench family.
# Keep installs and version checks together. A partial image must fail the build.
RUN mkdir -p /opt/uv/tools /root/.local/share/uv \
    && UV_TOOL_BIN_DIR=/usr/local/bin UV_TOOL_DIR=/opt/uv/tools \
       uv tool install --python-preference system "specify-cli==1.5.1" \
    && ln -sfn /opt/uv/tools /root/.local/share/uv/tools \
    && npm install -g @fission-ai/openspec@2.5.0 \
    && spec_version="$(specify --version)" && echo "$spec_version" \
    && test "$spec_version" = "specify 1.5.1" \
    && open_version="$(OPENSPEC_TELEMETRY=0 openspec --version)" && echo "$open_version" \
    && test "$open_version" = "2.5.0"

# Shared OpenSpec/Speckit project bootstrapper. Keep it with the spec-driven
# CLIs so every developer bench can initialize the same agent context files.
COPY files/openspeckit/ /usr/local/share/openspeckit/
RUN chmod 0755 /usr/local/share/openspeckit/setup-openspeckit \
    && ln -sfn /usr/local/share/openspeckit/setup-openspeckit /usr/local/bin/setup-openspeckit \
    && ln -sfn setup-openspeckit /usr/local/bin/setup-openspec-speckit-project

# OpenSpec Claude commands and skills live with the devBench OpenSpec CLI.
RUN mkdir -p /etc/skel/.claude/commands/opsx \
    && mkdir -p /etc/skel/.claude/skills/opsx-clarify \
    && mkdir -p /etc/skel/.claude/skills/opsx-analyze
COPY files/claude/commands/opsx/ /etc/skel/.claude/commands/opsx/
COPY files/claude/skills/opsx-clarify/ /etc/skel/.claude/skills/opsx-clarify/
COPY files/claude/skills/opsx-analyze/ /etc/skel/.claude/skills/opsx-analyze/

# Shared, project-agnostic Speckit worktree helpers for all developer benches.
COPY files/ct/ct-functions.zsh /usr/local/share/ct/ct-functions.zsh
COPY files/ct/claude/ /usr/local/share/ct/claude/
RUN chmod 0644 /usr/local/share/ct/ct-functions.zsh \
    && chmod 0755 /usr/local/share/ct/claude/speckit-dashboard.sh \
        /usr/local/share/ct/claude/speckit-dashboard-sync.sh \
        /usr/local/share/ct/claude/speckit-dash-toggle.sh \
    && chmod 0644 /usr/local/share/ct/claude/prompts/speckit-dashboard-full.md \
    && mkdir -p /etc/skel/.claude/prompts \
    && cp /usr/local/share/ct/claude/speckit-dashboard.sh /etc/skel/.claude/speckit-dashboard.sh \
    && cp /usr/local/share/ct/claude/speckit-dashboard-sync.sh /etc/skel/.claude/speckit-dashboard-sync.sh \
    && cp /usr/local/share/ct/claude/speckit-dash-toggle.sh /etc/skel/.claude/speckit-dash-toggle.sh \
    && cp /usr/local/share/ct/claude/prompts/speckit-dashboard-full.md /etc/skel/.claude/prompts/speckit-dashboard-full.md \
    && chmod 0755 /etc/skel/.claude/speckit-dashboard.sh \
        /etc/skel/.claude/speckit-dashboard-sync.sh \
        /etc/skel/.claude/speckit-dash-toggle.sh \
    && chmod 0644 /etc/skel/.claude/prompts/speckit-dashboard-full.md

# Speckit worktree bootstrap. This installs a stable command outside Speckit
# itself so generated Speckit files can be refreshed and the worktree workflow
# can be reapplied afterwards.
COPY files/speckit-worktree/templates /usr/local/share/speckit-worktree/templates
COPY files/speckit-worktree/speckit-worktree-enable /usr/local/bin/speckit-worktree-enable
RUN chmod 0755 /usr/local/bin/speckit-worktree-enable && \
    find /usr/local/share/speckit-worktree/templates -type f \( -name '*.sh' -o -name '*.zsh' -o -name '*.ps1' \) -exec chmod 0755 {} + && \
    find /usr/local/share/speckit-worktree/templates -type f ! \( -name '*.sh' -o -name '*.zsh' -o -name '*.ps1' \) -exec chmod 0644 {} +

# ========================================
# ESTATE COMMANDS (openRepoShape + openRepoTools)
# ========================================
# VENDORED, never fetched at build time: the build network may route github.com
# through a VPN tunnel whose MTU breaks TLS, which is why the Oh My Zsh plugins
# in Layer 0 come from apt rather than a clone. These copies are pinned by
# commit and per-file sha256 in ../upstream-pin.yaml, one source block per
# repository; `update-upstream.py check` is what says they still are, and it
# runs in CI (.github/workflows/speckit-git-bash.yml) and in the devcontainer
# suite.
#
# TWO SOURCES, ONE DIRECTION. openRepoTools pins openRepoShape (as a submodule
# in that repository, mounted and verified against the pinned checkout's own
# scripts/repo_shape.py) because `park`, `resume` and `status` are tested against
# the estate standard they walk. openRepoShape pins nothing of openRepoTools' and
# does not know it exists. This image is downstream of both pins and holds a
# vendored COPY of each, at the commit its own source block in
# ../upstream-pin.yaml names — that copying does not add a dependency between
# the two repositories, only two independent commits landing beside each other
# under /usr/local/bin.
#
# `park`, `resume` and `status` were vendored from files/openrepotools/
# (opensoft/openRepoTools), not from files/openreposhape/: the two verbs moved
# there so the estate-resolver they share is reviewed once for the whole estate
# rather than once per standard, and `status` — the read-only view of the same
# estate, which runs nothing — was added there on the same resolver. That
# vendor directory held four files then: itself, `park`, `resume` and
# `status`. `openRepoTools --install` grew to ELEVEN under lane-collision-
# protocol Amendment 11 (those four plus `restart`, `lanes`, and the four
# lane helpers `lanes-edit.sh`, `lane-start`, `lane-end` and `link-estates`
# with the alias table `repos.tsv` they read), and now places FIFTEEN:
# Amendment 18 Addendums 1 and 2 retired `restart` from `$PATH` — `lane
# <name>` does its act and more, so the count did not move when one word
# left as another arrived — and Amendment 17(a) added `lane-handoff` as the
# swap's shell form, which is the file that raised eleven to twelve. The
# upstream `lane-rename` command raises it to thirteen, and
# opensoft/workBenches#119's two Claude Code launch commands — `claude-current`,
# the Claude Code a launch starts, and `claude-restart-check`, the RESTART
# NEEDED line the shared status line prints — raise it to FIFTEEN, listed LAST
# in the shim's own `INSTALLABLES`. All fifteen are vendored under
# files/openrepotools/ and all fifteen are COPIED into this image below, chmod
# 0755 — `repos.tsv` included, because the installer stamps every one of the
# fifteen executable and this image mirrors that, not the upstream mode its
# own pin row records for that one file.
# files/openreposhape/ still vendors only the shim (`openRepoShape` itself)
# and the manifest template below.
#
# THE OTHER SIX ARTIFACTS `--install` ALSO PLACES ARE NOT HERE. The
# `handoff`, `lane-swap` and `restart` skills' `SKILL.md`, and the `handoff`,
# `ctx` and `swap` command files, are vendored under files/openrepotools/
# skills/ and files/openrepotools/commands/ so `--install` can place them
# from beside itself with no fetch — and the two merged entries in
# `~/.claude/settings.json` (the `SessionStart` entry and lane-collision-
# protocol Amendment 12's `UserPromptSubmit` name guard) need no vendored
# bytes at all. None of the six is `COPY`'d into this image: they are
# PER-USER, written under a `$HOME` (`~/.claude-profiles/shared/...` and
# `~/.claude/...`), and this build has no user's `$HOME` to write them into.
# `scripts/setup-estate-commands.sh` places them on the host instead, the same
# ones `openRepoTools --install` would place by hand.
#
# files/openreposhape/templates/ is NOT copied. It is a fixture input for
# devBenches/devcontainer.test/test-speckit-git-feature.sh, which derives its
# three-leg project.yaml from the pinned template; the image installs commands.
# Do not "fix" the omission.
#
# PATH, said out loud: Layer 0 writes $HOME/.local/bin AHEAD of the inherited
# PATH into /etc/skel/.zshrc and /etc/skel/.bashrc (base-image/Dockerfile:261
# and :270), so an `--install` of either command run in an interactive
# container shell SHADOWS these pinned copies with whatever the upstream main
# holds. A non-interactive `docker exec` uses this image's own ENV PATH, where
# these win. Accepted, not fixed: fetching at build time is what the network
# constraint above forbids. One exception: an `openRepoShape --install` run
# FROM this copy places these same bytes and writes the same record beside
# them (THE RECORD, below), so that shadowing copy stays on the release too.
#
# `openRepoShape --version` prints `openRepoShape (opensoft/openRepoShape @
# 8cda13970f2cb03fb3e2d4d4d6f79bd895ef40d4)`: the ref its record names, which
# is the commit ../upstream-pin.yaml pins, unless `$OPENREPOSHAPE_REF` is set
# for the run, which wins; `$OPENREPOSHAPE_REPO`, when set, also replaces the
# `opensoft/openRepoShape` it prints. `openRepoTools --version` still prints
# `openRepoTools (opensoft/openRepoTools @ main)`, not its pinned commit: that
# shim's own `_REF` defaults to `main` upstream and this image sets no
# override. The identity of these bytes is ../upstream-pin.yaml, not what
# either command says about itself.
COPY files/openreposhape/openRepoShape /usr/local/bin/openRepoShape
COPY files/openrepotools/openRepoTools /usr/local/bin/openRepoTools
COPY files/openrepotools/park /usr/local/bin/park
COPY files/openrepotools/resume /usr/local/bin/resume
COPY files/openrepotools/status /usr/local/bin/status
COPY files/openrepotools/lane files/openrepotools/lane-worktrees /usr/local/bin/
COPY files/openrepotools/lanes files/openrepotools/lanes-index /usr/local/bin/
COPY files/openrepotools/lane-handoff /usr/local/bin/lane-handoff
COPY files/openrepotools/lane-rename /usr/local/bin/lane-rename
COPY files/openrepotools/lanes-edit.sh /usr/local/bin/lanes-edit.sh
COPY files/openrepotools/lane-start /usr/local/bin/lane-start
COPY files/openrepotools/lane-end /usr/local/bin/lane-end
COPY files/openrepotools/link-estates /usr/local/bin/link-estates
COPY files/openrepotools/repos.tsv /usr/local/bin/repos.tsv
COPY files/openrepotools/claude-current /usr/local/bin/claude-current
COPY files/openrepotools/claude-restart-check /usr/local/bin/claude-restart-check
RUN chmod 0755 /usr/local/bin/openRepoShape /usr/local/bin/openRepoTools \
    /usr/local/bin/park /usr/local/bin/resume /usr/local/bin/status \
    /usr/local/bin/lane /usr/local/bin/lanes /usr/local/bin/lane-handoff /usr/local/bin/lane-rename \
    /usr/local/bin/lanes-edit.sh \
    /usr/local/bin/lane-start /usr/local/bin/lane-end /usr/local/bin/link-estates \
    /usr/local/bin/repos.tsv \
    /usr/local/bin/claude-current /usr/local/bin/claude-restart-check \
    /usr/local/bin/lanes-index /usr/local/bin/lane-worktrees

# THE RECORD (opensoft/workBenches#153). From v1.0.1 the openRepoShape launcher
# reads the ref it runs at from `<command>.ref` beside itself and stays on it:
# it fetches setup.sh at that ref, setup.sh clones the standard at it
# (`--shape-ref`), and `--doctor` checks its clone out at it. With no record it
# follows main, so the v1.0.1 bytes above would scaffold from whatever main
# holds. The record is written HERE, not vendored: every file under
# files/openreposhape/ is a pinned copy with a row in ../upstream-pin.yaml,
# and this one is not upstream's. It names the 40-hex commit the pin's
# `openreposhape` block names, the v1.0.1 release commit that tag v1.0.1
# points to on release/v1.0, rather than the tag, because a tag can be moved
# and a commit cannot; the launcher's own ref check accepts either.
# devcontainer.test/test-base-image-dockerfile.sh fails when this commit and
# the pin's differ, so a re-pin that forgets this line is caught.
RUN printf '%s\n' 8cda13970f2cb03fb3e2d4d4d6f79bd895ef40d4 > /usr/local/bin/openRepoShape.ref

# THE WHOLE VENDORED TREE, A SECOND TIME, UNDER /usr/local/share — and the two
# are not redundant (opensoft/workBenches#90). The fifteen copies above are
# the ones a non-interactive `docker exec` resolves through this image's ENV
# PATH. THESE are the ones `--install` is run FROM at container start, and it
# needs its whole install set laid out beside it: `--install` copies each of
# its twenty-nine artifacts from its own directory when they are there and
# FETCHES the ones that are not (openRepoTools#26's all-or-nothing rule). Run
# from /usr/local/bin, where skills/ and commands/ are not, six of the
# twenty-nine would go to the network — which is exactly what the vendoring
# note above forbids. Run from here, none of them can.
#
# WHY A CONTAINER RUNS `--install` AT ALL, when the fifteen above are already
# on PATH: `~/.local/bin` is not a mount (docker-compose.mounts.yml persists
# ~/.claude, ~/.claude-profiles, ~/.agents, ~/.local/lib/workbenches and
# ~/.local/state/workbenches, never ~/.local/bin), so a RECREATE resets it to
# what this image baked and takes the estate's lane commands with it. The image
# copies cannot stand in for them: they place none of the six per-user
# artifacts (`--install` writes those under a $HOME this build does not have —
# see THE OTHER SIX above), neither of the two `~/.claude/settings.json`
# entries, and nothing re-points `~/projects/xFactory/lanes-edit.sh`, whose
# target is the INSTALLED path. files/estate/estate-commands-start carries the
# full account, measured.
COPY files/openrepotools/ /usr/local/share/openrepotools/
RUN find /usr/local/share/openrepotools -maxdepth 1 -type f -exec chmod 0755 {} + && \
    find /usr/local/share/openrepotools/skills /usr/local/share/openrepotools/commands \
        -type f -exec chmod 0644 {} + && \
    test -x /usr/local/share/openrepotools/openRepoTools && \
    test -x /usr/local/share/openrepotools/link-estates && \
    test -f /usr/local/share/openrepotools/skills/handoff/SKILL.md && \
    test -f /usr/local/share/openrepotools/commands/handoff.md

# THE START-UP STEP AND THE ENTRYPOINT THAT RUNS IT. The entrypoint is wired
# here, ABOVE this file's own `CMD` at the bottom, and the order is load-
# bearing: an ENTRYPOINT instruction resets a CMD inherited from the base
# image, so a `CMD` declared before it would be discarded and every dev bench
# would come up with no default command. devcontainer.test/test-base-image-
# dockerfile.sh asserts that ordering statically, because no suite in this
# repository can run `docker build`.
COPY files/estate/estate-commands-start /usr/local/share/workbenches/estate-commands-start
COPY files/estate/workbench-entrypoint /usr/local/bin/workbench-entrypoint
RUN chmod 0755 /usr/local/share/workbenches/estate-commands-start \
    /usr/local/bin/workbench-entrypoint
ENTRYPOINT ["/usr/local/bin/workbench-entrypoint"]

# ========================================
# AI META-HARNESS (OMNIGENT)
# ========================================
# Omnigent wraps the Layer 0 codex/claude CLIs behind one CLI + web UI.
# Installed as a system-wide uv tool: executables land in /usr/local/bin (on
# PATH for every user) and the tool venv under /opt/uv-tools (readable by the
# Layer 3 non-root user, not root-only /root). The published wheel bundles the
# prebuilt web UI, so no npm build runs here. Prereqs (uv, Node 22, tmux,
# bubblewrap, codex, claude) are all inherited from Layer 0.
RUN UV_TOOL_DIR=/opt/uv-tools UV_TOOL_BIN_DIR=/usr/local/bin \
    uv tool install --python-preference system "omnigent==0.1.1" \
    && chmod -R a+rX /opt/uv-tools \
    && omnigent --version

# A legacy parent can expose a launcher that only root can follow. Reuse its
# binary without downloading a new version or changing permissions on /root.
RUN <<'GROK'
set -eu
mkdir -p /opt/grok/bin
cd /opt/grok/bin
if ! command -v grok >/dev/null 2>&1; then
    stage="$(mktemp -d)"
    mkdir -p "$stage/bin"
    HOME="$stage" GROK_BIN_DIR="$stage/bin" PATH="$stage/bin:$PATH" \
        timeout 300s bash -o pipefail -c 'curl -fsSL https://x.ai/cli/install.sh | bash'
    install -m 0755 -T "$stage/bin/grok" grok
    ln -sfn /opt/grok/bin/grok /usr/local/bin/grok
    for name in agent gork; do
        [ "$stage/bin/$name" -ef "$stage/bin/grok" ] || continue
        command -v "$name" >/dev/null 2>&1 && continue
        local_bin="/usr/local/bin/$name"
        shared_bin="/opt/grok/bin/$name"
        if [ ! -e "$local_bin" ] && [ ! -L "$local_bin" ] && [ ! -e "$shared_bin" ] && [ ! -L "$shared_bin" ]; then
            ln -sT grok "$shared_bin"
            ln -sT "$shared_bin" "$local_bin"
        fi
    done
    if [ -d "$stage/.grok/completions" ]; then
        mkdir -p /opt/grok/completions
        cp -a "$stage/.grok/completions/." /opt/grok/completions/
        chmod -R a+rX /opt/grok/completions
    fi
    rm -rf -- "$stage"
elif [ -L grok ]; then
    case "$(readlink -f grok)" in
        /root/.grok/downloads/grok-linux-*)
            # Remove only aliases belonging to the old Grok binary. A different
            # provider later on PATH must remain reachable by the bench user.
            for name in agent gork; do
                [ -L "$name" ] && [ "$name" -ef grok ] || continue
                local_bin="/usr/local/bin/$name"
                if [ -L "$local_bin" ] && [ "$local_bin" -ef grok ]; then
                    unlink "$local_bin"
                fi
                unlink "$name"
                if ! command -v "$name" >/dev/null 2>&1 && [ ! -e "$local_bin" ] && [ ! -L "$local_bin" ]; then
                    ln -sT grok "$name"
                    ln -sT "/opt/grok/bin/$name" "$local_bin"
                fi
            done
            published="$(mktemp ./grok.XXXXXXXX)"
            install -m 0755 -T grok "$published"
            mv -Tf "$published" grok
            ;;
    esac
fi
GROK
# Root can follow a private launcher even when the bench account cannot.
USER 1000:1000
RUN HOME=/tmp grok --version
USER root

# System-wide Corepack cache
ENV COREPACK_HOME=/opt/corepack
COPY retry-download.sh install-testing-tools.sh /tmp/
RUN mkdir -p /opt/corepack && \
    timeout --kill-after=10s 300 bash /tmp/retry-download.sh corepack prepare "yarn@${YARN_VERSION}" --activate

# ========================================
# GENERIC TESTING TOOLS
# ========================================

# Install tech-stack-independent testing tools (MCP servers, API testing,
# load testing, security scanning, accessibility, code quality, utilities)
# and preload Chromium into the shared Playwright cache for all dev benches.
RUN --mount=type=cache,target=/root/.cache/pip \
    --mount=type=cache,target=/root/.cache/uv \
    --mount=type=cache,target=/root/.npm \
    bash /tmp/install-testing-tools.sh && rm -f /tmp/install-testing-tools.sh /tmp/retry-download.sh

# Container-safe SonarQube/SonarCloud environment. These helpers make auth
# usable without libsecret.
COPY files/sonarqube/sonarqube-cli-env.sh /usr/local/share/sonarqube/sonarqube-cli-env.sh
COPY files/sonarqube/sonar-env /usr/local/bin/sonar-env
# Keep these small configuration operations in one filesystem layer. Separate
# RUN instructions exhausted overlay2's depth budget after bench personalization.
RUN <<'DEVELOPER_SETUP'
set -eu
chmod 0644 /usr/local/share/sonarqube/sonarqube-cli-env.sh
chmod 0755 /usr/local/bin/sonar-env
ln -sfn /usr/local/share/sonarqube/sonarqube-cli-env.sh /etc/profile.d/sonarqube-cli.sh

# ========================================
# ZSH PLUGINS (into /etc/skel)
# ========================================

# Install Oh My Zsh plugins into /etc/skel (oh-my-zsh itself is from Layer 0).
# Use Ubuntu packages instead of a GitHub `git clone`: the build network may
# route github.com through a VPN tunnel whose MTU breaks TLS during the clone,
# while the apt mirror is direct and reliable. Symlink the packaged scripts
# into the layout Oh My Zsh expects (<plugin>/<plugin>.plugin.zsh).
apt-get update
export DEBIAN_FRONTEND=noninteractive
apt-get -y install --no-install-recommends \
    zsh-autosuggestions \
    zsh-syntax-highlighting
apt-get clean
rm -rf /var/lib/apt/lists/*
mkdir -p /etc/skel/.oh-my-zsh/plugins/zsh-autosuggestions \
         /etc/skel/.oh-my-zsh/plugins/zsh-syntax-highlighting
ln -sf /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
       /etc/skel/.oh-my-zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.plugin.zsh
ln -sf /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
       /etc/skel/.oh-my-zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.plugin.zsh

# Ensure .zshrc exists (Layer 0 should provide it, but handle missing/stale cache)
if [ ! -f /etc/skel/.zshrc ]; then \
        echo 'export ZSH="$HOME/.oh-my-zsh"' > /etc/skel/.zshrc && \
        echo 'ZSH_THEME="powerlevel10k/powerlevel10k"' >> /etc/skel/.zshrc && \
        echo 'plugins=(git)' >> /etc/skel/.zshrc && \
        echo 'source $ZSH/oh-my-zsh.sh' >> /etc/skel/.zshrc; \
    fi

# Update /etc/skel/.zshrc to include plugins
sed -i 's/plugins=(git)/plugins=(git zsh-autosuggestions zsh-syntax-highlighting)/' /etc/skel/.zshrc

# Source Speckit worktree helpers from global shell startup so they remain
# available even when benches mount a host ~/.zshrc over the generated one.
printf '\n# DevBench Speckit worktree helpers\n[[ -f /usr/local/share/ct/ct-functions.zsh ]] && source /usr/local/share/ct/ct-functions.zsh\n' >> /etc/zsh/zshrc && \
    printf '\n# DevBench Speckit worktree helpers\n[ -f /usr/local/share/ct/ct-functions.zsh ] && . /usr/local/share/ct/ct-functions.zsh\n' >> /etc/bash.bashrc

# Source SonarQube CLI env defaults from global interactive shell startup.
printf '\n# DevBench SonarQube CLI environment\n[ -f /usr/local/share/sonarqube/sonarqube-cli-env.sh ] && . /usr/local/share/sonarqube/sonarqube-cli-env.sh\n' >> /etc/zsh/zshrc && \
    printf '\n# DevBench SonarQube CLI environment\n[ -f /usr/local/share/sonarqube/sonarqube-cli-env.sh ] && . /usr/local/share/sonarqube/sonarqube-cli-env.sh\n' >> /etc/bash.bashrc

# Make Grok available in zsh and bash shells created from /etc/skel.
if ! grep -q '/opt/grok/bin' /etc/skel/.zshrc; then \
        echo '' >> /etc/skel/.zshrc && \
        echo '# Grok CLI' >> /etc/skel/.zshrc && \
        echo 'export PATH="/opt/grok/bin:$HOME/.grok/bin:$PATH"' >> /etc/skel/.zshrc && \
        echo 'if [[ -d /opt/grok/completions/zsh ]]; then fpath=(/opt/grok/completions/zsh $fpath); fi' >> /etc/skel/.zshrc && \
        echo 'autoload -Uz compinit && compinit -C' >> /etc/skel/.zshrc; \
    fi && \
    if ! grep -q '/opt/grok/bin' /etc/skel/.bashrc; then \
        echo '' >> /etc/skel/.bashrc && \
        echo '# Grok CLI' >> /etc/skel/.bashrc && \
        echo 'export PATH="/opt/grok/bin:$HOME/.grok/bin:$PATH"' >> /etc/skel/.bashrc && \
        echo '[[ -r /opt/grok/completions/bash/grok.bash ]] && source /opt/grok/completions/bash/grok.bash' >> /etc/skel/.bashrc; \
    fi

# Add bash_profile to /etc/skel (force zsh when bash is requested)
echo '# Force zsh when bash is requested' > /etc/skel/.bash_profile && \
    echo 'if [ -n "$PS1" ] && [ -z "$ZSH_VERSION" ]; then' >> /etc/skel/.bash_profile && \
    echo '    exec /bin/zsh -l' >> /etc/skel/.bash_profile && \
    echo 'fi' >> /etc/skel/.bash_profile && \
    echo '' >> /etc/skel/.bash_profile && \
    echo '# Fallback: source bashrc if we somehow end up in bash' >> /etc/skel/.bash_profile && \
    echo '[ -f ~/.bashrc ] && source ~/.bashrc' >> /etc/skel/.bash_profile

# Add git credential helper to /etc/skel/.gitconfig
git config --system credential.helper gh
DEVELOPER_SETUP

# Default command. It is the ARGUMENT LIST of the ENTRYPOINT wired in the
# ESTATE COMMANDS section above, which runs the start-up step and then execs
# this — and it must stay BELOW that instruction, because an ENTRYPOINT resets
# a CMD inherited from the base image (opensoft/workBenches#90).
CMD ["sleep", "infinity"]
