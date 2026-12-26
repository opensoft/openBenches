#!/bin/bash
# Shared AI CLI Installation Script
# Version: 2.1.0
#
# USER-AGNOSTIC: Runs as root, installs to system-wide paths.
# All npm globals go to /usr/local (default root prefix).
# Bun is expected at /opt/bun (set via BUN_INSTALL env in Dockerfile).
# OpenCode plugin goes to /opt/opencode.
# npm-installed CLIs use the system npm global-bin path.
#
# Installs:
#   - Herdr terminal workspace manager
#   - Pi Coding Agent
#   - OpenCode (installed from the official npm platform package)
#   - oh-my-opencode plugin (installed from the published npm package)
#     Includes built-in agents: Sisyphus, oracle, librarian, explore, frontend, etc.
#   - Auth plugins (opencode-gemini-auth, opencode-openai-codex-auth)
#   - Other AI CLIs (Codex, Gemini, Copilot, etc.)
#   - Google Antigravity CLI (agy), checksum-gated opt-in
#   - Claude Code (current npm stable release)
#   - Kimi Code (Moonshot AI, Kimi K3), Qwen Code (Alibaba), Z.AI GLM Coding
#     Plan helper (chelper), DeepSeek Harness (dsh, developer preview)
#   - Amp CLI (Sourcegraph), Aider, OpenHands CLI, Cursor CLI (cursor-agent),
#     MiniMax Code (mcode, via native installer)
#
# Note: OpenAgents agent files (openagent.md, opencoder.md) are copied via
#       Dockerfile, not installed by this script
#
# Usage in Dockerfile:
#   COPY install-ai-clis.sh ai-cli-contract.sh ai-cli-install-helpers.sh /tmp/
#   RUN bash /tmp/install-ai-clis.sh

set -e

INSTALL_SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ai-cli-contract.sh
. "$INSTALL_SCRIPT_DIR/ai-cli-contract.sh"
# shellcheck source=ai-cli-install-helpers.sh
. "$INSTALL_SCRIPT_DIR/ai-cli-install-helpers.sh"

# ========================================
# DEBUG AND TIMEOUT CONFIGURATION
# ========================================
DEBUG="${DEBUG:-1}"
COMMAND_TIMEOUT="${COMMAND_TIMEOUT:-300}"  # 5 minutes per general command
NPM_INSTALL_TIMEOUT="${NPM_INSTALL_TIMEOUT:-600}"  # 10 minutes for npm package installs
NPM_VERSION="${NPM_VERSION:-12.0.2}"
GIT_CLONE_TIMEOUT="${GIT_CLONE_TIMEOUT:-900}"  # 15 minutes for slow GitHub clones
RELEASE_DOWNLOAD_TIMEOUT="${RELEASE_DOWNLOAD_TIMEOUT:-3600}"  # 60 minutes for slow GitHub release assets
BUN_OPERATIONS_TIMEOUT="${BUN_OPERATIONS_TIMEOUT:-900}"  # 15 minutes for bun ops
UV_TOOL_INSTALL_TIMEOUT="${UV_TOOL_INSTALL_TIMEOUT:-3600}"  # 60 minutes for Python tool installs
INSTALL_ANTIGRAVITY_CLI="${INSTALL_ANTIGRAVITY_CLI:-0}"
ANTIGRAVITY_INSTALL_URL="${ANTIGRAVITY_INSTALL_URL:-https://antigravity.google/cli/install.sh}"
ANTIGRAVITY_INSTALL_SHA256="${ANTIGRAVITY_INSTALL_SHA256:-}"
HERDR_INSTALL_URL="${HERDR_INSTALL_URL:-https://herdr.dev/install.sh}"
HERDR_INSTALL_SHA256="${HERDR_INSTALL_SHA256:-bf83668c944cff30b3365eee5a4fe15ff61a4b749ab0c73b98e7a203f70893dd}"

log_debug() {
    if [ "$DEBUG" = "1" ]; then
        echo "[DEBUG $(date '+%Y-%m-%d %H:%M:%S')] $*" >&2
    fi
}

log_info() {
    echo "[INFO $(date '+%Y-%m-%d %H:%M:%S')] $*"
}

log_error() {
    echo "[ERROR $(date '+%Y-%m-%d %H:%M:%S')] $*" >&2
}

run_with_timeout() {
    local timeout="$1"
    local description="$2"
    shift 2
    
    log_debug "Running with timeout ${timeout}s: $description"
    log_debug "Command: $@"
    
    if timeout "$timeout" "$@"; then
        log_debug "✓ Completed successfully: $description"
        return 0
    else
        local exit_code=$?
        if [ $exit_code -eq 124 ]; then
            log_error "✗ Timeout ($timeout s) while: $description"
            log_error "Command that timed out: $@"
        else
            log_error "✗ Failed with exit code $exit_code while: $description"
        fi
        return $exit_code
    fi
}

ensure_selective_npm_scripts() {
    local current_version

    current_version="$(npm --version)"
    if [ "$current_version" != "$NPM_VERSION" ]; then
        log_info "Installing npm ${NPM_VERSION} for selective lifecycle-script controls..."
        run_with_timeout "$NPM_INSTALL_TIMEOUT" "npm ${NPM_VERSION} install" \
            npm install -g "npm@${NPM_VERSION}" || return 1
        hash -r
    fi

    npm install --help | grep -Fq -- '--allow-scripts'
}

ensure_system_uv_tool_paths() {
    mkdir -p "$SYSTEM_UV_TOOL_DIR" "$SYSTEM_UV_TOOL_BIN_DIR" /root/.local/share/uv
    ln -sfn "$SYSTEM_UV_TOOL_DIR" /root/.local/share/uv/tools
}

run_system_uv_tool_install() {
    local description="$1"
    shift

    ensure_system_uv_tool_paths
    run_with_timeout "$UV_TOOL_INSTALL_TIMEOUT" "$description" env \
        UV_TOOL_BIN_DIR="$SYSTEM_UV_TOOL_BIN_DIR" \
        UV_TOOL_DIR="$SYSTEM_UV_TOOL_DIR" \
        uv tool install "$@" --python-preference system
}

check_system_resources() {
    log_debug "Checking system resources..."
    log_debug "Memory: $(free -h | head -2)"
    log_debug "Disk: $(df -h / | tail -1)"
    log_debug "CPU: $(nproc) cores"
    log_debug "Available disk in /tmp: $(df -h /tmp | tail -1)"
}

ensure_claude_runnable() {
    if command -v claude >/dev/null 2>&1 && claude --version >/dev/null 2>&1; then
        log_info "Claude Code runnable check passed: $(claude --version)"
        return 0
    fi

    log_error "Claude Code package did not produce a runnable claude CLI"
    return 1
}

log_info "=========================================="
log_info "Installing AI CLI Tools"
log_info "=========================================="
log_info ""

check_system_resources

# ========================================
# SYSTEM PATH SETUP
# ========================================
# npm globals install to /usr/local by default when running as root
# Bun is pre-installed at /opt/bun by Dockerfile

export BUN_INSTALL="${BUN_INSTALL:-/opt/bun}"
export PATH="/opt/bun/bin:$PATH"
SYSTEM_UV_TOOL_DIR="${SYSTEM_UV_TOOL_DIR:-/opt/uv/tools}"
SYSTEM_UV_TOOL_BIN_DIR="${SYSTEM_UV_TOOL_BIN_DIR:-/usr/local/bin}"

log_debug "Verifying Bun installation"
if which bun >/dev/null 2>&1; then
    log_debug "Bun found at: $(which bun)"
    log_debug "Bun version: $(bun --version)"
else
    log_error "Bun not found in PATH (expected at /opt/bun/bin)"
fi

log_info "Installing Claude Code CLI from the current npm stable release..."
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Claude Code npm install" \
    npm install --prefer-online -g --include=optional --allow-scripts=@anthropic-ai/claude-code --strict-allow-scripts @anthropic-ai/claude-code@latest; then
    log_error "Claude Code installation failed (continuing)"
else
    # npm's selective install-script policy blocks Claude Code's native-binary
    # hook. Run the package hook explicitly after the optional binary package
    # has been installed so the global launcher is usable.
    claude_package_root="$(npm root -g)/@anthropic-ai/claude-code"
    if [ -f "$claude_package_root/install.cjs" ]; then
        if ! run_with_timeout "$COMMAND_TIMEOUT" "Claude Code native binary setup" \
            node "$claude_package_root/install.cjs"; then
            log_error "Claude Code native binary setup failed (continuing)"
        fi
    else
        log_error "Claude Code package install hook is missing (continuing)"
    fi
fi

ensure_claude_runnable || true

log_info "Installing OpenAI Codex CLI..."
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Codex npm install" npm install --prefer-online -g @openai/codex@latest; then
    log_error "Codex installation failed (continuing)"
fi

log_info "Installing Google Gemini CLI..."
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Gemini npm install" npm install --prefer-online -g @google/gemini-cli; then
    log_error "Gemini CLI installation failed (continuing)"
fi

log_info "Installing Pi Coding Agent..."
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Pi Coding Agent npm install" \
    npm install --prefer-online -g --ignore-scripts @earendil-works/pi-coding-agent; then
    log_error "Pi Coding Agent installation failed (continuing)"
fi

log_info "Installing Herdr terminal workspace manager..."
if [ -z "$HERDR_INSTALL_SHA256" ]; then
    log_error "Herdr installer checksum is not set; set HERDR_INSTALL_SHA256 to enable installation (skipping)"
else
    herdr_installer="$(mktemp)"
    if run_with_timeout "$RELEASE_DOWNLOAD_TIMEOUT" "Herdr installer download" \
        curl -fsSL --retry 3 --connect-timeout 10 --max-time 60 \
            -o "$herdr_installer" "$HERDR_INSTALL_URL"; then
        if ! printf '%s  %s\n' "$HERDR_INSTALL_SHA256" "$herdr_installer" | sha256sum -c - >/dev/null 2>&1; then
            log_error "Herdr installer checksum verification failed (skipping)"
        elif ! run_with_timeout "$RELEASE_DOWNLOAD_TIMEOUT" "Herdr install" \
            env HERDR_INSTALL_DIR=/usr/local/bin sh "$herdr_installer"; then
            log_error "Herdr installation failed (continuing)"
        fi
    else
        log_error "Herdr installer download failed (continuing)"
    fi
    rm -f "$herdr_installer"
fi

if [ "$INSTALL_ANTIGRAVITY_CLI" = "1" ] || [ "$INSTALL_ANTIGRAVITY_CLI" = "true" ]; then
    log_info "Installing Google Antigravity CLI..."
    if [ -z "$ANTIGRAVITY_INSTALL_SHA256" ]; then
        log_error "Antigravity install requested but ANTIGRAVITY_INSTALL_SHA256 is not set (skipping)"
    else
        antigravity_installer="$(mktemp)"
        if run_with_timeout "120" "Antigravity installer download" \
            curl -fsSL "$ANTIGRAVITY_INSTALL_URL" -o "$antigravity_installer" &&
           printf '%s  %s\n' "$ANTIGRAVITY_INSTALL_SHA256" "$antigravity_installer" | sha256sum -c - >/dev/null 2>&1 &&
           run_with_timeout "300" "Antigravity CLI install" bash "$antigravity_installer" --skip-aliases --skip-path; then
            if [ -x "$HOME/.local/bin/agy" ] && [ ! -x /usr/local/bin/agy ]; then
                cp "$HOME/.local/bin/agy" /usr/local/bin/agy
                chmod +x /usr/local/bin/agy
            fi
            log_info "Antigravity CLI installed to $(command -v agy || printf '/usr/local/bin/agy')"
        else
            log_error "Antigravity CLI installation failed or checksum verification failed (continuing)"
        fi
        rm -f "$antigravity_installer"
    fi
else
    log_info "Skipping Google Antigravity CLI install; set INSTALL_ANTIGRAVITY_CLI=1 and ANTIGRAVITY_INSTALL_SHA256 to enable"
fi

log_info "Installing GitHub Copilot CLI..."
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "GitHub Copilot npm install" npm install --prefer-online -g @github/copilot; then
    log_error "GitHub Copilot installation failed (continuing)"
fi

log_info "Installing Grok CLI (xAI)..."
# The native installer may link both commands to a download inside its HOME.
# Stage privately, then publish the executable without retaining the download.
grok_home="$(mktemp -d)"
mkdir -p "$grok_home/bin" /opt/grok/bin
# A bin directory outside PATH makes the native installer also write to /usr/local/bin.
run_with_timeout "$COMMAND_TIMEOUT" "Grok native install" \
    env HOME="$grok_home" GROK_BIN_DIR="$grok_home/bin" PATH="$grok_home/bin:$PATH" \
    bash -o pipefail -c 'curl -fsSL https://x.ai/cli/install.sh | bash'
install -m 0755 -T "$grok_home/bin/grok" /opt/grok/bin/grok
ln -sfn /opt/grok/bin/grok /usr/local/bin/grok
for name in agent gork; do
    [ "$grok_home/bin/$name" -ef "$grok_home/bin/grok" ] || continue
    command -v "$name" >/dev/null 2>&1 && continue
    local_bin="/usr/local/bin/$name"
    shared_bin="/opt/grok/bin/$name"
    if [ ! -e "$local_bin" ] && [ ! -L "$local_bin" ] && [ ! -e "$shared_bin" ] && [ ! -L "$shared_bin" ]; then
        ln -sT grok "$shared_bin"
        ln -sT "$shared_bin" "$local_bin"
    fi
done
if [ -d "$grok_home/.grok/completions" ]; then
    mkdir -p /opt/grok/completions
    cp -a "$grok_home/.grok/completions/." /opt/grok/completions/
    chmod -R a+rX /opt/grok/completions
fi
rm -rf -- "$grok_home"

# Some newer CLIs ship native postinstall build steps (pty/FFI bindings, spawn
# helpers). npm blocks arbitrary install scripts by default; explicitly allow
# only the ones required by the packages installed below.
NPM_NATIVE_ALLOW_SCRIPTS="@moonshot-ai/kimi-code,node-pty,@qwen-code/audio-capture,@deepseek-ai/dsh-subprocess-local,koffi,@google/genai,protobufjs"
if ! ensure_selective_npm_scripts; then
    log_error "npm ${NPM_VERSION} selective lifecycle-script controls are unavailable"
    exit 1
fi

log_info "Installing Moonshot Kimi Code CLI (Kimi K3)..."
# Kimi Code: Moonshot AI's terminal coding agent (https://github.com/MoonshotAI/kimi-code)
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Kimi Code npm install" npm install --prefer-online -g --allow-scripts="$NPM_NATIVE_ALLOW_SCRIPTS" @moonshot-ai/kimi-code@latest; then
    log_error "Kimi Code installation failed (continuing)"
fi

log_info "Installing Qwen Code CLI..."
# Qwen Code: Alibaba's terminal coding agent (https://github.com/QwenLM/qwen-code)
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Qwen Code npm install" npm install --prefer-online -g --allow-scripts="$NPM_NATIVE_ALLOW_SCRIPTS" @qwen-code/qwen-code@latest; then
    log_error "Qwen Code installation failed (continuing)"
fi

log_info "Installing Z.AI GLM Coding Plan helper (chelper)..."
# Coding Tool Helper: Z.AI's official wizard for wiring GLM Coding Plan into
# Claude Code, OpenCode, Crush, and Factory Droid (not a standalone agent).
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Z.AI coding-helper npm install" npm install --prefer-online -g @z_ai/coding-helper@latest; then
    log_error "Z.AI coding-helper installation failed (continuing)"
fi

log_info "Installing DeepSeek Harness (dsh)..."
# DeepSeek Harness: DeepSeek AI's open-source, plugin-based agent harness
# (https://github.com/deepseek-ai/deepseek-harness). Developer preview as of
# this writing; not added to required_clis below since it may break between
# releases.
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "DeepSeek Harness npm install" npm install --prefer-online -g --allow-scripts="$NPM_NATIVE_ALLOW_SCRIPTS" @deepseek-ai/dsh@latest; then
    log_error "DeepSeek Harness installation failed (continuing)"
fi

log_info "Installing Amp CLI (Sourcegraph)..."
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Amp CLI npm install" npm install --prefer-online -g @ampcode/cli@latest; then
    log_error "Amp CLI installation failed (continuing)"
else
    # The package's postinstall can run before its optional platform package is
    # available, leaving a placeholder launcher behind. Re-run it after npm has
    # finished resolving optional dependencies so the native binary is linked.
    amp_package_root="$(npm root -g)/@ampcode/cli"
    if [ -f "$amp_package_root/install.cjs" ]; then
        if ! run_with_timeout "$COMMAND_TIMEOUT" "Amp CLI native binary setup" \
            node "$amp_package_root/install.cjs"; then
            log_error "Amp CLI native binary setup failed (continuing)"
        fi
    else
        log_error "Amp CLI package install hook is missing (continuing)"
    fi
fi

log_info "Installing Aider..."
if run_system_uv_tool_install "Aider install" --python python3.12 --with pip aider-chat@latest; then
    log_info "Aider installed (aider)"
else
    log_error "Aider installation failed (continuing)"
fi

log_info "Installing OpenHands CLI..."
if run_system_uv_tool_install "OpenHands install" openhands --python 3.12; then
    log_info "OpenHands CLI installed (openhands)"
else
    log_error "OpenHands installation failed (continuing)"
fi

log_info "Installing Cursor CLI..."
# Cursor's terminal agent; native installer places the binary under
# $HOME/.local/bin, exposed as both 'agent' and 'cursor-agent'. Grok's CLI
# also ships a binary literally named 'agent' (installed above), so only
# claim the unambiguous 'cursor-agent' name in /usr/local/bin; skip 'agent'
# here entirely to avoid silently overriding or being shadowed by Grok's.
if run_with_timeout "$COMMAND_TIMEOUT" "Cursor CLI install" bash -o pipefail -c 'curl -fsSL https://cursor.com/install | bash'; then
    cursor_launcher=""
    if [ -e "$HOME/.local/bin/cursor-agent" ]; then
        cursor_launcher="$HOME/.local/bin/cursor-agent"
    elif [ -e "$HOME/.local/bin/agent" ]; then
        cursor_launcher="$HOME/.local/bin/agent"
    fi

    # Cursor's launcher resolves its own directory and expects the bundled
    # node executable and index.js alongside it. Publish the complete bundle
    # under a canonical launcher name, including for legacy agent-only layouts.
    if [ -n "$cursor_launcher" ] && ! publish_cursor_bundle "$cursor_launcher"; then
        log_error "Cursor CLI bundle is incomplete after installation (continuing)"
    fi
    if command -v cursor-agent >/dev/null 2>&1 && cursor-agent --version >/dev/null 2>&1; then
        log_info "Cursor CLI installed to $(command -v cursor-agent)"
    else
        log_error "Cursor CLI is not runnable after installation (continuing)"
    fi
else
    log_error "Cursor CLI installation failed (continuing)"
fi

log_info "Installing MiniMax Code CLI (mcode)..."
# Keep MiniMax's self-relative launcher, current-release pointer, and runtime
# together in one shared location instead of copying only its launcher script.
if run_with_timeout "$COMMAND_TIMEOUT" "MiniMax Code CLI install" \
    bash -o pipefail -c 'curl -fsSL https://filecdn.minimax.chat/public/install.sh | MCODE_INSTALL_DIR=/opt/minimax-code MCODE_NO_MODIFY_PATH=1 bash'; then
    missing_mcode_launcher=false
    for mcode_command in mcode mcode-tools; do
        mcode_launcher="/opt/minimax-code/bin/$mcode_command"
        if [ ! -x "$mcode_launcher" ]; then
            log_error "MiniMax Code CLI launcher is missing: $mcode_launcher"
            missing_mcode_launcher=true
        fi
    done
    if [ "$missing_mcode_launcher" = true ]; then
        exit 1
    fi

    # Upstream creates root-owned files with private modes; all bench users
    # need read/execute access to the shared, immutable image installation.
    chmod -R a+rX /opt/minimax-code

    ln -sfn /opt/minimax-code/bin/mcode /usr/local/bin/mcode
    ln -sfn /opt/minimax-code/bin/mcode-tools /usr/local/bin/mcode-tools

    # MCode records active process IDs below the installation root even for
    # read-only commands such as --version. Keep the image payload immutable,
    # but provide a sticky shared runtime directory so arbitrary bench UIDs can
    # create and remove only their own activity records.
    install -d -m 1777 /opt/minimax-code/.mcode-active

    if command -v mcode >/dev/null 2>&1 \
        && command -v mcode-tools >/dev/null 2>&1 \
        && mcode --version >/dev/null 2>&1 \
        && mcode-tools --version >/dev/null 2>&1; then
        log_info "MiniMax Code CLI installed to $(command -v mcode): $(mcode --version)"
        log_info "MiniMax Code tools installed to $(command -v mcode-tools): $(mcode-tools --version)"
    else
        log_error "MiniMax Code CLI is not runnable after installation (continuing)"
    fi

else
    log_error "MiniMax Code CLI installation failed (continuing)"
fi

install_opencode_release() {
    local opencode_version="${OPENCODE_VERSION:-latest}"
    local opencode_arch
    local opencode_url
    local opencode_dir="/tmp/opencode-release"
    local opencode_bin

    case "$(uname -m)" in
        x86_64|amd64)
            opencode_arch="x64"
            ;;
        aarch64|arm64)
            opencode_arch="arm64"
            ;;
        *)
            log_error "Unsupported OpenCode release architecture: $(uname -m)"
            return 1
            ;;
    esac

    if [ "$opencode_version" = "latest" ]; then
        opencode_version=$(curl --http1.1 -fsSL --retry 3 --connect-timeout 10 --speed-time 20 --speed-limit 1024 --max-time 60 \
            https://registry.npmjs.org/opencode-ai/latest | jq -r '.version // empty')
    fi

    if [ -z "$opencode_version" ] || [ "$opencode_version" = "null" ]; then
        log_error "Could not resolve latest OpenCode release version"
        return 1
    fi

    opencode_url="https://registry.npmjs.org/opencode-linux-${opencode_arch}/-/opencode-linux-${opencode_arch}-${opencode_version}.tgz"
    rm -rf "$opencode_dir"
    mkdir -p "$opencode_dir"

    if ! run_with_timeout "$RELEASE_DOWNLOAD_TIMEOUT" "OpenCode release download" \
        curl --http1.1 -fsSL --retry 2 --connect-timeout 10 --speed-time 20 --speed-limit 1024 \
            -o "$opencode_dir/opencode.tgz" "$opencode_url"; then
        return 1
    fi

    if ! tar -xzf "$opencode_dir/opencode.tgz" -C "$opencode_dir"; then
        log_error "Failed to extract OpenCode npm platform archive"
        return 1
    fi

    opencode_bin=$(find "$opencode_dir" -type f -name opencode -perm /111 2>/dev/null | head -1)
    if [ -z "$opencode_bin" ] || [ ! -x "$opencode_bin" ]; then
        log_error "OpenCode binary not found in release archive"
        return 1
    fi

    install -m 0755 "$opencode_bin" /usr/local/bin/opencode
    log_info "OpenCode ${opencode_version} installed to /usr/local/bin/opencode from npm platform package"
}

build_opencode_from_source() {
    log_debug "Cloning OpenCode repository from upstream..."
    if ! run_with_timeout "$GIT_CLONE_TIMEOUT" "OpenCode git clone" git -c http.version=HTTP/1.1 clone --depth 1 --single-branch --no-tags --filter=blob:none https://github.com/anomalyco/opencode.git /tmp/opencode; then
        log_error "Failed to clone OpenCode repository"
        return 1
    fi

    cd /tmp/opencode
    log_debug "Current directory: $(pwd)"
    log_debug "Directory contents: $(ls -la | head -20)"
    
    log_info "Running bun install for OpenCode..."
    OPENCODE_BUILD_TIMEOUT=900  # 15 minutes for single-target compile
    if command -v bun >/dev/null 2>&1; then
        log_debug "Bun is available, using it for installation"
        case "$(uname -m)" in
            x86_64|amd64)
                OPENCODE_BUN_CPU="x64"
                ;;
            aarch64|arm64)
                OPENCODE_BUN_CPU="arm64"
                ;;
            armv7l|armv6l)
                OPENCODE_BUN_CPU="arm"
                ;;
            *)
                OPENCODE_BUN_CPU="$(uname -m)"
                ;;
        esac
        log_debug "Installing the OpenCode CLI and app workspaces for linux/${OPENCODE_BUN_CPU}"
        if run_with_timeout "$BUN_OPERATIONS_TIMEOUT" "OpenCode bun install" \
            bun install \
                --filter=./packages/opencode \
                --filter=./packages/app \
                --os=linux \
                --cpu="${OPENCODE_BUN_CPU}"; then
            log_info "Building OpenCode for linux/${OPENCODE_BUN_CPU}..."
            # --single builds only for the current platform instead of all 8+ targets
            if ! run_with_timeout "$OPENCODE_BUILD_TIMEOUT" "OpenCode bun build --single" bun run --cwd packages/opencode build --single; then
                log_error "OpenCode build failed"
            fi
        else
            log_error "OpenCode bun install failed (continuing)"
        fi
    else
        log_error "Bun not available, cannot build OpenCode (requires bun)"
    fi
    
    # Find the compiled binary and install it directly
    OPENCODE_BIN=$(find /tmp/opencode/packages/opencode/dist -name "opencode" -type f -executable 2>/dev/null | head -1)
    if [ -n "$OPENCODE_BIN" ] && [ -x "$OPENCODE_BIN" ]; then
        cp "$OPENCODE_BIN" /usr/local/bin/opencode
        chmod +x /usr/local/bin/opencode
        log_info "OpenCode installed to /usr/local/bin/opencode"
    else
        log_error "OpenCode binary not found after build (continuing)"
    fi
    
    cd -
}

log_info "Installing OpenCode AI..."
# OpenCode: open source AI coding agent (https://github.com/anomalyco/opencode).
# Prefer official release binaries; fall back to source build only if needed.
if ! install_opencode_release; then
    log_error "OpenCode release install failed, falling back to source build"
    build_opencode_from_source || log_error "OpenCode source build failed"
fi

# ========================================
# OH-MY-OPENCODE (OMO) PLUGIN SETUP
# ========================================
# Note: OpenAgents agent files (openagent.md, opencoder.md) are provided
# via Dockerfile COPY step, not installed here
install_oh_my_opencode_package() {
    local tmp_dir metadata version tarball_url omo_arch platform_package platform_metadata platform_tarball_url plugin_src shared_skills_src wrapper_src bin_name

    tmp_dir="$(mktemp -d)"
    log_debug "Resolving latest oh-my-opencode package metadata..."
    if ! metadata="$(curl --http1.1 -fsSL --retry 2 --connect-timeout 10 --max-time 60 https://registry.npmjs.org/oh-my-opencode/latest)"; then
        log_error "Failed to resolve oh-my-opencode npm metadata"
        rm -rf "$tmp_dir"
        return 1
    fi

    version="$(printf '%s' "$metadata" | jq -r '.version')"
    tarball_url="$(printf '%s' "$metadata" | jq -r '.dist.tarball')"
    if [ -z "$version" ] || [ "$version" = "null" ] || [ -z "$tarball_url" ] || [ "$tarball_url" = "null" ]; then
        log_error "Invalid oh-my-opencode npm metadata"
        rm -rf "$tmp_dir"
        return 1
    fi

    case "$(uname -m)" in
        x86_64|amd64)
            omo_arch="x64"
            ;;
        aarch64|arm64)
            omo_arch="arm64"
            ;;
        *)
            log_error "Unsupported oh-my-opencode architecture: $(uname -m)"
            rm -rf "$tmp_dir"
            return 1
            ;;
    esac

    platform_package="oh-my-opencode-linux-${omo_arch}"
    if ! platform_metadata="$(curl --http1.1 -fsSL --retry 2 --connect-timeout 10 --max-time 60 "https://registry.npmjs.org/${platform_package}/${version}")"; then
        log_error "Failed to resolve ${platform_package} ${version} npm metadata"
        rm -rf "$tmp_dir"
        return 1
    fi

    platform_tarball_url="$(printf '%s' "$platform_metadata" | jq -r '.dist.tarball')"
    if [ -z "$platform_tarball_url" ] || [ "$platform_tarball_url" = "null" ]; then
        log_error "Invalid ${platform_package} npm metadata"
        rm -rf "$tmp_dir"
        return 1
    fi

    log_info "Installing oh-my-opencode ${version} from npm tarballs..."
    mkdir -p "$tmp_dir/main" "$tmp_dir/platform"

    if ! run_with_timeout "$RELEASE_DOWNLOAD_TIMEOUT" "oh-my-opencode package download" curl --http1.1 -fsSL --retry 2 --connect-timeout 10 --speed-time 20 --speed-limit 1024 -o "$tmp_dir/oh-my-opencode.tgz" "$tarball_url"; then
        log_error "Failed to download oh-my-opencode package tarball"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! run_with_timeout "$RELEASE_DOWNLOAD_TIMEOUT" "oh-my-opencode platform package download" curl --http1.1 -fsSL --retry 2 --connect-timeout 10 --speed-time 20 --speed-limit 1024 -o "$tmp_dir/oh-my-opencode-platform.tgz" "$platform_tarball_url"; then
        log_error "Failed to download ${platform_package} package tarball"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! tar -xzf "$tmp_dir/oh-my-opencode.tgz" -C "$tmp_dir/main"; then
        log_error "Failed to extract oh-my-opencode package tarball"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! tar -xzf "$tmp_dir/oh-my-opencode-platform.tgz" -C "$tmp_dir/platform"; then
        log_error "Failed to extract ${platform_package} package tarball"
        rm -rf "$tmp_dir"
        return 1
    fi

    plugin_src="$tmp_dir/main/package/packages/omo-codex/plugin"
    shared_skills_src="$tmp_dir/main/package/packages/shared-skills"
    wrapper_src="$tmp_dir/platform/package/bin/oh-my-opencode.js"
    if [ ! -d "$plugin_src" ] || [ ! -d "$shared_skills_src" ] || [ ! -f "$wrapper_src" ]; then
        log_error "oh-my-opencode package is missing expected plugin payload"
        rm -rf "$tmp_dir"
        return 1
    fi

    rm -rf /opt/oh-my-opencode
    mkdir -p /opt/oh-my-opencode
    cp -a "$tmp_dir/main/package"/. /opt/oh-my-opencode/
    install -m 0755 "$wrapper_src" /opt/oh-my-opencode/oh-my-opencode-wrapper.js

    for bin_name in oh-my-opencode oh-my-openagent omo lazycodex lazycodex-ai; do
        cat > "/usr/local/bin/$bin_name" <<'EOF'
#!/bin/sh
export OMO_WRAPPER_PACKAGE_ROOT="${OMO_WRAPPER_PACKAGE_ROOT:-/opt/oh-my-opencode}"
export OMO_INVOCATION_NAME="${0##*/}"
exec node /opt/oh-my-opencode/oh-my-opencode-wrapper.js "$@"
EOF
        chmod 0755 "/usr/local/bin/$bin_name"
    done

    log_debug "Installing oh-my-opencode plugin payload..."
    rm -rf /opt/opencode/plugin/oh-my-opencode /opt/opencode/shared-skills
    mkdir -p /opt/opencode/plugin/oh-my-opencode /opt/opencode/shared-skills /opt/opencode/plugin/oh-my-opencode/node_modules/@oh-my-opencode
    cp -a "$plugin_src"/. /opt/opencode/plugin/oh-my-opencode/
    cp -a "$shared_skills_src"/. /opt/opencode/shared-skills/
    ln -sfn /opt/opencode/shared-skills /opt/opencode/plugin/oh-my-opencode/node_modules/@oh-my-opencode/shared-skills

    rm -rf "$tmp_dir"
}

log_info "Installing oh-my-opencode package and plugin..."
if ! install_oh_my_opencode_package; then
    log_error "Failed to install oh-my-opencode"
else
    log_info "Installing auth plugins..."
    cd /opt/opencode/plugin
    if command -v bun >/dev/null 2>&1; then
        log_debug "Installing Gemini auth plugin via bun..."
        run_with_timeout "$COMMAND_TIMEOUT" "Gemini auth plugin" bun add opencode-gemini-auth@1.4.15 || log_error "Gemini auth plugin install failed"
        log_debug "Installing Codex auth plugin via bun..."
        run_with_timeout "$COMMAND_TIMEOUT" "Codex auth plugin" bun add opencode-openai-codex-auth@4.4.0 || log_error "Codex auth plugin install failed"
    else
        log_debug "Bun not available for auth plugins, skipping"
    fi
    cd -

    # Also create symlink in /etc/skel so users get plugin dir
    mkdir -p /etc/skel/.opencode
    ln -sf /opt/opencode/plugin /etc/skel/.opencode/plugin
fi

log_info "Installing Letta Code..."
# Letta Code: memory-first coding agent (https://github.com/letta-ai/letta-code)
if ! run_with_timeout "$NPM_INSTALL_TIMEOUT" "Letta Code npm install" npm install --prefer-online -g @letta-ai/letta-code@latest; then
    log_error "Letta Code installation failed (continuing)"
fi

log_info "Installing NotebookLM tools..."
# notebooklm-py: Python CLI + API for NotebookLM (notebooklm command)
# Base install only — no browser deps needed in container; auth mounted from host
if run_system_uv_tool_install "notebooklm-py install" notebooklm-py; then
    log_info "notebooklm-py CLI installed (notebooklm)"
else
    log_error "notebooklm-py installation failed (continuing)"
fi

# notebooklm-mcp-cli: MCP server + nlm CLI for AI agent integration
# Auth is done on the host (requires browser); tokens mounted into container
# Install into a shared uv tools directory instead of root's home so bench
# users can execute the launchers from /usr/local/bin.
# notebooklm-py and notebooklm-mcp-cli both publish notebooklm-mcp. Let the
# dedicated MCP package own that shared launcher while preserving notebooklm
# from notebooklm-py and adding nlm from notebooklm-mcp-cli.
if run_system_uv_tool_install "NotebookLM MCP CLI install" notebooklm-mcp-cli --force; then
    log_info "NotebookLM MCP CLI installed (nlm, notebooklm-mcp)"
else
    log_error "NotebookLM MCP CLI installation failed (continuing)"
fi

log_info "=========================================="
log_info "AI CLI Tools Installation Complete!"
log_info "=========================================="
log_info ""

required_clis=("${WORKBENCHES_REQUIRED_AI_CLIS[@]}")
missing_clis=()
for cli in "${required_clis[@]}"; do
    if ! command -v "$cli" >/dev/null 2>&1; then
        missing_clis+=("$cli")
    fi
done

if command -v claude >/dev/null 2>&1 && ! claude --version >/dev/null 2>&1; then
    missing_clis+=("claude(runnable)")
fi

if command -v cursor-agent >/dev/null 2>&1 && ! cursor-agent --version >/dev/null 2>&1; then
    missing_clis+=("cursor-agent(runnable)")
fi

if command -v grok >/dev/null 2>&1 && ! grok --version >/dev/null 2>&1; then
    missing_clis+=("grok(runnable)")
fi

if command -v mcode >/dev/null 2>&1 && ! mcode --version >/dev/null 2>&1; then
    missing_clis+=("mcode(runnable)")
fi

if command -v mcode-tools >/dev/null 2>&1 && ! mcode-tools --version >/dev/null 2>&1; then
    missing_clis+=("mcode-tools(runnable)")
fi

if command -v amp >/dev/null 2>&1 && ! amp --version >/dev/null 2>&1; then
    missing_clis+=("amp(runnable)")
fi

if [ "${#missing_clis[@]}" -gt 0 ]; then
    log_error "Missing required AI CLIs after installation: ${missing_clis[*]}"
    exit 1
fi

log_info "Installed tools:"
log_info "  - Claude Code (claude) [npm stable package]"
log_info "  - OpenAI Codex (codex)"
log_info "  - Google Gemini (gemini)"
log_info "  - Pi Coding Agent (pi)"
log_info "  - Herdr terminal workspace manager (herdr)"
if command -v agy >/dev/null 2>&1; then
    log_info "  - Google Antigravity CLI (agy)"
else
    log_info "  - Google Antigravity CLI (agy) [checksum-gated opt-in, skipped]"
fi
log_info "  - GitHub Copilot CLI (copilot)"
if command -v grok >/dev/null 2>&1; then
    log_info "  - Grok CLI (grok)"
else
    log_info "  - Grok CLI (grok) [install skipped or failed]"
fi
log_info "  - OpenCode (opencode)"
log_info "  - oh-my-opencode (omo)"
log_info "  - Letta Code (letta)"
log_info "  - NotebookLM CLI (notebooklm) [auth via host browser]"
log_info "  - NotebookLM MCP CLI (nlm) [auth via host browser]"
log_info "  - Moonshot Kimi Code (kimi)"
log_info "  - Qwen Code (qwen)"
if command -v chelper >/dev/null 2>&1; then
    log_info "  - Z.AI Coding Plan helper (chelper) [configures other tools, not a standalone agent]"
else
    log_info "  - Z.AI Coding Plan helper (chelper) [install skipped or failed]"
fi
if command -v dsh >/dev/null 2>&1; then
    log_info "  - DeepSeek Harness (dsh) [developer preview]"
else
    log_info "  - DeepSeek Harness (dsh) [install skipped or failed, developer preview]"
fi
log_info "  - Amp CLI (amp)"
log_info "  - Aider (aider)"
log_info "  - OpenHands CLI (openhands)"
log_info "  - Cursor CLI (cursor-agent)"
if command -v mcode >/dev/null 2>&1 && command -v mcode-tools >/dev/null 2>&1; then
    log_info "  - MiniMax Code (mcode, mcode-tools)"
else
    log_info "  - MiniMax Code (mcode, mcode-tools) [install skipped or failed]"
fi
log_info ""
log_info "Agent files (openagent.md, opencoder.md) provided via Dockerfile COPY"
log_info ""
log_info "Final system resource check:"
check_system_resources
log_info "Installation script completed at $(date '+%Y-%m-%d %H:%M:%S')"
