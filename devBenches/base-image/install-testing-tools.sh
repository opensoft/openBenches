#!/bin/bash
# Generic Testing Tools Installation Script
# Version: 1.0.4
#
# Installs tech-stack-independent testing tools into the dev-bench-base image
# (Layer 1a) so all benches inherit them.
#
# NOTE: Browser binaries are installed into a shared global cache path
#       ($PLAYWRIGHT_BROWSERS_PATH, default /ms-playwright) so all dev benches
#       inherit Chromium without putting the download in Layer 3.
#
# Categories:
#   1. Browser Automation MCP Servers (npm) — no browsers, just the servers
#   2. API Testing (hurl, httpie, bruno)
#   3. Load / Performance Testing (k6, artillery, wrk)
#   4. Security / Vulnerability Scanning (semgrep, snyk)
#   5. Accessibility Testing (pa11y, axe-core)
#   6. Code Quality (shellcheck, hadolint, actionlint, SonarQube CLI, SonarScanner CLI)
#   7. General Utilities (jq, yq, mkcert, websocat, json-server)
#   8. Contract / Mock Testing (pact, mockoon)
#
# Usage in Dockerfile:
#   COPY retry-download.sh install-testing-tools.sh /tmp/
#   RUN bash /tmp/install-testing-tools.sh

set -e

# ========================================
# DEBUG AND TIMEOUT CONFIGURATION
# ========================================
DEBUG="${DEBUG:-1}"
# Explicit per-tool settings take precedence over a caller's general timeout.
# Browser and CLI postinstalls may need longer than the usual five minutes.
LARGE_NPM_TIMEOUT="${LARGE_NPM_TIMEOUT:-${COMMAND_TIMEOUT:-1200}}"
COMMAND_TIMEOUT="${COMMAND_TIMEOUT:-300}"
PYTHON_TOOLS_TIMEOUT="${PYTHON_TOOLS_TIMEOUT:-1800}"  # Semgrep is large and pip resolution can be slow on constrained networks
PLAYWRIGHT_VERSION="${PLAYWRIGHT_VERSION:-1.61.1}"
SONAR_SCANNER_VERSION="${SONAR_SCANNER_VERSION:-8.1.0.6389}"
SONARQUBE_CLI_VERSION="${SONARQUBE_CLI_VERSION:-1.2.0.3278}"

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
    log_debug "Command: $*"

    if timeout --kill-after=10s "$timeout" "$@"; then
        log_debug "✓ Completed successfully: $description"
        return 0
    else
        local exit_code=$?
        if [ $exit_code -eq 124 ]; then
            log_error "✗ Timeout ($timeout s) while: $description"
            log_error "Command that timed out: $*"
        else
            log_error "✗ Failed with exit code $exit_code while: $description"
        fi
        return $exit_code
    fi
}

# Keep the entire retry loop within the command's original time budget.
run_download() {
    local budget="$1" description="$2"
    shift 2
    run_with_timeout "$budget" "$description" bash "$(dirname -- "${BASH_SOURCE[0]}")/retry-download.sh" "$@"
}

check_system_resources() {
    log_debug "Checking system resources..."
    log_debug "Memory: $(free -h | head -2)"
    log_debug "Disk: $(df -h / | tail -1)"
    log_debug "CPU: $(nproc) cores"
    log_debug "Available disk in /tmp: $(df -h /tmp | tail -1)"
}

# Detect architecture for binary downloads
ARCH=$(uname -m)
case "$ARCH" in
    x86_64)  ARCH_ALT="amd64"; ARCH_HURL="x86_64" ;;
    aarch64) ARCH_ALT="arm64"; ARCH_HURL="aarch64" ;;
    *)       ARCH_ALT="$ARCH"; ARCH_HURL="$ARCH" ;;
esac

log_info "=========================================="
log_info "Installing Generic Testing Tools"
log_info "=========================================="
log_info ""
log_info "Architecture: $ARCH ($ARCH_ALT)"
log_info ""

check_system_resources

# ========================================
# APT PACKAGES
# ========================================
log_info "Installing apt packages (jq, shellcheck, wrk, unzip)..."
if run_with_timeout "$COMMAND_TIMEOUT" "apt packages install" bash -c \
    'apt-get update && export DEBIAN_FRONTEND=noninteractive && apt-get -y install --no-install-recommends jq shellcheck wrk unzip && apt-get clean && rm -rf /var/lib/apt/lists/*'; then
    log_info "  ✓ jq $(jq --version 2>/dev/null || echo 'installed')"
    log_info "  ✓ shellcheck $(shellcheck --version 2>/dev/null | head -2 | tail -1 || echo 'installed')"
    log_info "  ✓ wrk installed"
    log_info "  ✓ unzip installed"
else
    log_error "apt packages installation failed (continuing)"
fi

# ========================================
# PIP PACKAGES
# ========================================
log_info "Installing Python testing tools (httpie, semgrep)..."

if command -v uv >/dev/null 2>&1; then
    if ! run_with_timeout "$PYTHON_TOOLS_TIMEOUT" "Python testing tools uv install" uv pip install --system --break-system-packages httpie semgrep; then
        log_error "Python testing tools uv installation failed; falling back to pip"
        log_info "  Installing HTTPie with pip..."
        if ! run_with_timeout "$COMMAND_TIMEOUT" "HTTPie pip install" pip install --break-system-packages httpie; then
            log_error "HTTPie installation failed (continuing)"
        fi

        log_info "  Installing Semgrep with pip..."
        if ! run_with_timeout "$PYTHON_TOOLS_TIMEOUT" "Semgrep pip install" pip install --break-system-packages semgrep; then
            log_error "Semgrep installation failed (continuing)"
        fi
    fi
else
    log_info "  Installing HTTPie with pip..."
    if ! run_with_timeout "$COMMAND_TIMEOUT" "HTTPie pip install" pip install --break-system-packages httpie; then
        log_error "HTTPie installation failed (continuing)"
    fi

    log_info "  Installing Semgrep with pip..."
    if ! run_with_timeout "$PYTHON_TOOLS_TIMEOUT" "Semgrep pip install" pip install --break-system-packages semgrep; then
        log_error "Semgrep installation failed (continuing)"
    fi
fi

# ========================================
# NPM GLOBAL PACKAGES
# ========================================
log_info "Installing npm global packages..."

# --- Browser Automation MCP Servers (no browsers) ---
log_info "  Installing Playwright CLI ${PLAYWRIGHT_VERSION}..."
if ! run_download "$COMMAND_TIMEOUT" "Playwright npm install" npm install -g "playwright@${PLAYWRIGHT_VERSION}"; then
    log_error "Playwright CLI installation failed (continuing)"
fi

log_info "  Installing Playwright MCP server..."
if ! run_download "$COMMAND_TIMEOUT" "Playwright MCP npm install" npm install -g @playwright/mcp@latest; then
    log_error "Playwright MCP installation failed (continuing)"
fi

log_info "  Installing Chrome DevTools MCP server..."
if ! run_download "$COMMAND_TIMEOUT" "Chrome DevTools MCP npm install" npm install -g chrome-devtools-mcp@latest; then
    log_error "Chrome DevTools MCP installation failed (continuing)"
fi

log_info "  Installing shared Chromium browser cache..."
if run_download 900 "Playwright Chromium install" bash -c \
    'mkdir -p "${PLAYWRIGHT_BROWSERS_PATH:-/ms-playwright}" && chmod 1777 "${PLAYWRIGHT_BROWSERS_PATH:-/ms-playwright}" && playwright install --with-deps chromium'; then
    log_info "  ✓ Playwright Chromium installed to ${PLAYWRIGHT_BROWSERS_PATH:-/ms-playwright}"
else
    log_error "Playwright Chromium installation failed (continuing)"
fi

# --- API Testing ---
log_info "  Installing Bruno CLI..."
if ! run_download "$COMMAND_TIMEOUT" "Bruno CLI npm install" npm install -g @usebruno/cli; then
    log_error "Bruno CLI installation failed (continuing)"
fi

# --- Load Testing ---
log_info "  Installing Artillery..."
if ! run_download "$LARGE_NPM_TIMEOUT" "Artillery npm install" npm install -g artillery; then
    log_error "Artillery installation failed (continuing)"
fi

# --- Security ---
log_info "  Installing Snyk CLI..."
if ! run_download "$LARGE_NPM_TIMEOUT" "Snyk npm install" npm install -g snyk; then
    log_error "Snyk CLI installation failed (continuing)"
fi

# --- Accessibility Testing ---
log_info "  Installing pa11y..."
if ! run_download "$COMMAND_TIMEOUT" "pa11y npm install" npm install -g pa11y; then
    log_error "pa11y installation failed (continuing)"
fi

log_info "  Installing axe-core CLI..."
if ! run_download "$COMMAND_TIMEOUT" "axe-core CLI npm install" npm install -g @axe-core/cli; then
    log_error "axe-core CLI installation failed (continuing)"
fi

# --- Mock / Utility ---
log_info "  Installing json-server..."
if ! run_download "$COMMAND_TIMEOUT" "json-server npm install" npm install -g json-server; then
    log_error "json-server installation failed (continuing)"
fi

log_info "  Installing Mockoon CLI..."
if ! run_download "$COMMAND_TIMEOUT" "Mockoon CLI npm install" npm install -g @mockoon/cli; then
    log_error "Mockoon CLI installation failed (continuing)"
fi

# ========================================
# BINARY INSTALLS (from GitHub Releases)
# ========================================
log_info "Installing binary tools from GitHub releases..."

# --- SonarScanner CLI (SonarQube Cloud / Server project analysis) ---
log_info "  Installing SonarScanner CLI..."
SONAR_SCANNER_PLATFORM=""
case "$ARCH" in
    x86_64)        SONAR_SCANNER_PLATFORM="linux-x64" ;;
    aarch64|arm64) SONAR_SCANNER_PLATFORM="linux-aarch64" ;;
    *)             log_error "Unsupported architecture for SonarScanner CLI: $ARCH" ;;
esac

if [ -n "$SONAR_SCANNER_PLATFORM" ] && run_download "$COMMAND_TIMEOUT" "SonarScanner CLI download" bash -c \
    "curl -fsSL -o /tmp/sonar-scanner.zip https://binaries.sonarsource.com/Distribution/sonar-scanner-cli/sonar-scanner-cli-${SONAR_SCANNER_VERSION}-${SONAR_SCANNER_PLATFORM}.zip"; then
    if rm -rf /opt/sonar-scanner /opt/sonar-scanner-${SONAR_SCANNER_VERSION}-${SONAR_SCANNER_PLATFORM} \
        && unzip -q /tmp/sonar-scanner.zip -d /opt \
        && ln -sfn /opt/sonar-scanner-${SONAR_SCANNER_VERSION}-${SONAR_SCANNER_PLATFORM} /opt/sonar-scanner \
        && ln -sfn /opt/sonar-scanner/bin/sonar-scanner /usr/local/bin/sonar-scanner; then
        rm -f /tmp/sonar-scanner.zip
        log_info "  ✓ SonarScanner CLI $(sonar-scanner --version 2>/dev/null | head -1 || echo $SONAR_SCANNER_VERSION)"
    else
        rm -f /tmp/sonar-scanner.zip
        log_error "SonarScanner CLI extraction or install failed (continuing)"
    fi
else
    log_error "SonarScanner CLI installation failed (continuing)"
fi

# --- SonarQube CLI beta (issue explorer, secrets scanning, agent workflows) ---
log_info "  Installing SonarQube CLI..."
SONARQUBE_CLI_PLATFORM=""
case "$ARCH" in
    x86_64)        SONARQUBE_CLI_PLATFORM="linux-x86-64" ;;
    aarch64|arm64) SONARQUBE_CLI_PLATFORM="linux-arm64" ;;
    *)             log_error "Unsupported architecture for SonarQube CLI: $ARCH" ;;
esac

if [ -n "$SONARQUBE_CLI_PLATFORM" ] && run_download "$COMMAND_TIMEOUT" "SonarQube CLI download" bash -c \
    "curl -fsSL -o /usr/local/bin/sonar https://binaries.sonarsource.com/Distribution/sonarqube-cli/${SONARQUBE_CLI_VERSION}/linux/sonarqube-cli-${SONARQUBE_CLI_VERSION}-${SONARQUBE_CLI_PLATFORM}.bin || curl -fsSL -o /usr/local/bin/sonar https://binaries.sonarsource.com/Distribution/sonarqube-cli/${SONARQUBE_CLI_VERSION}/linux/sonarqube-cli-${SONARQUBE_CLI_VERSION}-${SONARQUBE_CLI_PLATFORM}.exe"; then
    chmod 0755 /usr/local/bin/sonar
    log_info "  ✓ SonarQube CLI $(sonar --version 2>/dev/null | head -1 || echo $SONARQUBE_CLI_VERSION)"
else
    log_error "SonarQube CLI installation failed (continuing)"
fi

# --- Hurl (HTTP request runner) ---
log_info "  Installing Hurl..."
HURL_VERSION="8.0.1"
if run_download "$COMMAND_TIMEOUT" "Hurl download" bash -o pipefail -c \
    "curl -fsSL https://github.com/Orange-OpenSource/hurl/releases/download/${HURL_VERSION}/hurl-${HURL_VERSION}-${ARCH_HURL}-unknown-linux-gnu.tar.gz | tar xz -C /tmp"; then
    cp /tmp/hurl-${HURL_VERSION}-${ARCH_HURL}-unknown-linux-gnu/bin/hurl /usr/local/bin/hurl
    cp /tmp/hurl-${HURL_VERSION}-${ARCH_HURL}-unknown-linux-gnu/bin/hurlfmt /usr/local/bin/hurlfmt
    chmod +x /usr/local/bin/hurl /usr/local/bin/hurlfmt
    rm -rf /tmp/hurl-*
    log_info "  ✓ Hurl $(hurl --version 2>/dev/null || echo $HURL_VERSION)"
else
    log_error "Hurl installation failed (continuing)"
fi

# --- k6 (load testing) ---
log_info "  Installing k6..."
K6_VERSION="v2.1.0"
if run_download "$COMMAND_TIMEOUT" "k6 download" bash -o pipefail -c \
    "curl -fsSL https://github.com/grafana/k6/releases/download/${K6_VERSION}/k6-${K6_VERSION}-linux-${ARCH_ALT}.tar.gz | tar xz -C /tmp"; then
    cp /tmp/k6-${K6_VERSION}-linux-${ARCH_ALT}/k6 /usr/local/bin/k6
    chmod +x /usr/local/bin/k6
    rm -rf /tmp/k6-*
    log_info "  ✓ k6 $(k6 version 2>/dev/null || echo $K6_VERSION)"
else
    log_error "k6 installation failed (continuing)"
fi

# --- Hadolint (Dockerfile linter) ---
log_info "  Installing Hadolint..."
HADOLINT_VERSION="v2.14.0"
case "$ARCH" in
    x86_64)        HADOLINT_ARCH="x86_64" ;;
    aarch64|arm64) HADOLINT_ARCH="arm64" ;;
    *)             HADOLINT_ARCH="$ARCH" ;;
esac
if run_download "$COMMAND_TIMEOUT" "Hadolint download" bash -c \
    "curl -fsSL -o /usr/local/bin/hadolint https://github.com/hadolint/hadolint/releases/download/${HADOLINT_VERSION}/hadolint-Linux-${HADOLINT_ARCH}"; then
    chmod +x /usr/local/bin/hadolint
    log_info "  ✓ Hadolint $(hadolint --version 2>/dev/null || echo $HADOLINT_VERSION)"
else
    log_error "Hadolint installation failed (continuing)"
fi

# --- actionlint (GitHub Actions linter) ---
log_info "  Installing actionlint..."
ACTIONLINT_VERSION="1.7.12"
if run_download "$COMMAND_TIMEOUT" "actionlint download" bash -o pipefail -c \
    "curl -fsSL https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_${ARCH_ALT}.tar.gz | tar xz -C /tmp actionlint"; then
    mv /tmp/actionlint /usr/local/bin/actionlint
    chmod +x /usr/local/bin/actionlint
    log_info "  ✓ actionlint $(actionlint --version 2>/dev/null | head -1 || echo $ACTIONLINT_VERSION)"
else
    log_error "actionlint installation failed (continuing)"
fi

# --- yq (YAML processor) ---
log_info "  Installing yq..."
YQ_VERSION="v4.53.3"
if run_download "$COMMAND_TIMEOUT" "yq download" bash -c \
    "curl -fsSL -o /usr/local/bin/yq https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_${ARCH_ALT}"; then
    chmod +x /usr/local/bin/yq
    log_info "  ✓ yq $(yq --version 2>/dev/null || echo $YQ_VERSION)"
else
    log_error "yq installation failed (continuing)"
fi

# --- mkcert (local HTTPS certs) ---
log_info "  Installing mkcert..."
MKCERT_VERSION="v1.4.4"
if run_download "$COMMAND_TIMEOUT" "mkcert download" bash -c \
    "curl -fsSL -o /usr/local/bin/mkcert https://github.com/FiloSottile/mkcert/releases/download/${MKCERT_VERSION}/mkcert-${MKCERT_VERSION}-linux-${ARCH_ALT}"; then
    chmod +x /usr/local/bin/mkcert
    log_info "  ✓ mkcert $(mkcert --version 2>/dev/null || echo $MKCERT_VERSION)"
else
    log_error "mkcert installation failed (continuing)"
fi

# --- websocat (WebSocket testing) ---
log_info "  Installing websocat..."
WEBSOCAT_VERSION="v1.14.1"
WEBSOCAT_ARCH="$ARCH"
if run_download "$COMMAND_TIMEOUT" "websocat download" bash -c \
    "curl -fsSL -o /usr/local/bin/websocat https://github.com/vi/websocat/releases/download/${WEBSOCAT_VERSION}/websocat.${WEBSOCAT_ARCH}-unknown-linux-musl"; then
    chmod +x /usr/local/bin/websocat
    log_info "  ✓ websocat $(websocat --version 2>/dev/null || echo $WEBSOCAT_VERSION)"
else
    log_error "websocat installation failed (continuing)"
fi

# --- Pact CLI (contract testing) ---
log_info "  Installing Pact CLI..."
PACT_VERSION="2.6.4"
case "$ARCH" in
    x86_64)        PACT_ARCH="x86_64" ;;
    aarch64|arm64) PACT_ARCH="arm64" ;;
    *)             PACT_ARCH="$ARCH_HURL" ;;
esac
if run_download "$COMMAND_TIMEOUT" "Pact CLI download" bash -o pipefail -c \
    "curl -fsSL https://github.com/pact-foundation/pact-standalone/releases/download/v${PACT_VERSION}/pact-${PACT_VERSION}-linux-${PACT_ARCH}.tar.gz | tar xz -C /opt"; then
    # Pact extracts to /opt/pact — symlink binaries
    for bin in /opt/pact/bin/*; do
        ln -sf "$bin" "/usr/local/bin/$(basename "$bin")" 2>/dev/null || true
    done
    printf '%s\n' \
        '#!/usr/bin/env bash' \
        'set -euo pipefail' \
        'case "${1:-}" in' \
        '  --version|-v|version)' \
        '    cat /opt/pact/lib/app/VERSION' \
        '    ;;' \
        '  ""|--help|-h|help)' \
        '    echo "Pact standalone $(cat /opt/pact/lib/app/VERSION)"' \
        '    echo "Commands: pact-broker, pact-message, pact-mock-service, pact-provider-verifier, pact-publish, pact-stub-service, pactflow"' \
        '    ;;' \
        '  *)' \
        '    echo "Unknown pact command: $1" >&2' \
        '    echo "Use pact --help to list installed standalone commands." >&2' \
        '    exit 64' \
        '    ;;' \
        'esac' \
        > /usr/local/bin/pact
    chmod +x /usr/local/bin/pact
    log_info "  ✓ Pact CLI $PACT_VERSION"
else
    log_error "Pact CLI installation failed (continuing)"
fi

# ========================================
# CLEANUP
# ========================================
log_info "Cleaning up temporary files..."
rm -rf /tmp/hurl-* /tmp/k6-* /tmp/actionlint* /tmp/sonar-scanner.zip 2>/dev/null || true

# ========================================
# SUMMARY
# ========================================
log_info ""
log_info "=========================================="
log_info "Generic Testing Tools Installation Complete!"
log_info "=========================================="
log_info ""
log_info "Installed tools:"
log_info "  Browser Automation MCP:"
log_info "    - Playwright MCP (@playwright/mcp)"
log_info "    - Chrome DevTools MCP (chrome-devtools-mcp)"
log_info "  API Testing:"
log_info "    - Hurl (hurl)"
log_info "    - HTTPie (http/https)"
log_info "    - Bruno CLI (bru)"
log_info "  Load / Performance Testing:"
log_info "    - k6"
log_info "    - Artillery (artillery)"
log_info "    - wrk"
log_info "  Security / Vulnerability Scanning:"
log_info "    - Semgrep (semgrep)"
log_info "    - Snyk CLI (snyk)"
log_info "  Accessibility Testing:"
log_info "    - pa11y"
log_info "    - axe-core CLI (axe)"
log_info "  Code Quality:"
log_info "    - ShellCheck (shellcheck)"
log_info "    - Hadolint (hadolint)"
log_info "    - actionlint"
log_info "    - SonarScanner CLI (sonar-scanner)"
log_info "    - SonarQube CLI (sonar)"
log_info "  General Utilities:"
log_info "    - jq"
log_info "    - yq"
log_info "    - mkcert"
log_info "    - websocat"
log_info "    - json-server"
log_info "  Contract / Mock Testing:"
log_info "    - Pact CLI (pact)"
log_info "    - Mockoon CLI (mockoon-cli)"
log_info ""
log_info "Playwright browsers path:"
log_info "  - ${PLAYWRIGHT_BROWSERS_PATH:-/ms-playwright}"
log_info "Chromium is preinstalled in dev-bench-base."
log_info "Projects that need a different Playwright version can still run:"
log_info "  playwright install chromium"
log_info ""
log_info "Final system resource check:"
check_system_resources
log_info "Installation script completed at $(date '+%Y-%m-%d %H:%M:%S')"
