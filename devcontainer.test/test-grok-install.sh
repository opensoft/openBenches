#!/usr/bin/env bash
# Exercise the production installer blocks in a disposable, offline image.
set -euo pipefail
cd "$(dirname "$0")/.."
base="base-image/Dockerfile"
dev="devBenches/base-image/Dockerfile"
shared="base-image/install-ai-clis.sh"

for recipe in "$base" "$dev"; do
    grep -A2 '^USER 1000:1000$' "$recipe" | grep -Fx 'RUN HOME=/tmp grok --version'
done

# The native installer also writes global links if its bin directory is absent from PATH.
{
    cat <<'DOCKER'
FROM ubuntu:24.04
ENV PATH="/opt/grok/bin:${PATH}"
RUN <<'FIXTURE'
set -eu
cat >/usr/local/bin/curl <<'CURL'
#!/bin/sh
cat <<'INSTALL'
set -eu
mkdir -p "$HOME/.grok/downloads" "$HOME/.grok/completions"
echo fixture > "$HOME/.grok/completions/grok"
binary="$HOME/.grok/downloads/grok-linux-test"
printf '%s\n' '#!/bin/sh' 'echo fixture-grok' > "$binary"
chmod 700 "$binary"
for name in grok agent gork; do
    ln -sf "$binary" "$GROK_BIN_DIR/$name"
    case ":$PATH:" in
        *":$GROK_BIN_DIR:"*) ;;
        *) ln -sf "$GROK_BIN_DIR/$name" "/usr/local/bin/$name" ;;
    esac
done
INSTALL
CURL
chmod 755 /usr/local/bin/curl
printf '%s\n' '#!/bin/sh' 'echo existing-agent' >/usr/local/bin/agent
chmod 755 /usr/local/bin/agent
FIXTURE
RUN <<'SHARED'
#!/bin/bash
set -eu
COMMAND_TIMEOUT=10
run_with_timeout() { shift 2; "$@"; }
DOCKER
    # shellcheck disable=SC2016 # The pattern must match the literal shell variable.
    sed -n '/^grok_home=/,/^rm -rf -- "\$grok_home"$/p' "$shared"
    cat <<'DOCKER'
test ! -e "$grok_home"
SHARED
DOCKER
    sed -n '/^USER 1000:1000$/,/^USER root$/p' "$base"
    dev_step=$(sed -n "/^RUN <<'GROK'$/,/^USER root$/p" "$dev")
    test -n "$dev_step"
    echo "$dev_step"
    cat <<'DOCKER'
USER 1000:1000
RUN test ! -x /root && test "$(grok --version)" = fixture-grok && \
    test "$(agent)" = existing-agent && test "$(gork)" = fixture-grok
USER root
# The fallback must also leave non-executable entries alone.
RUN unlink /opt/grok/completions/grok && unlink /opt/grok/bin/grok && unlink /usr/local/bin/grok && \
    unlink /opt/grok/bin/gork && unlink /usr/local/bin/gork && mkdir /usr/local/bin/gork
DOCKER
    echo "$dev_step"
    cat <<'DOCKER'
USER 1000:1000
RUN test "$(grok --version)" = fixture-grok && test "$(agent)" = existing-agent && \
    test "$(cat /opt/grok/completions/grok)" = fixture && test ! -e /usr/local/bin/gork/gork && test ! -e /opt/grok/bin/gork
USER root
# In a legacy parent only the private links hid the second provider from root.
RUN rmdir /usr/local/bin/gork && mv /usr/local/bin/agent /usr/bin/agent && touch /opt/grok/bin/grok.shared && \
    mkdir -p /root/.grok/downloads && mv /opt/grok/bin/grok /root/.grok/downloads/grok-linux-test && \
    for name in grok agent gork; do ln -sfn /root/.grok/downloads/grok-linux-test "/opt/grok/bin/$name"; done && \
    ln -sfn /opt/grok/bin/agent /usr/local/bin/agent && unlink /usr/local/bin/curl
DOCKER
    echo "$dev_step"
    cat <<'DOCKER'
USER 1000:1000
RUN test ! -x /root && test "$(grok --version)" = fixture-grok && \
    test "$(agent)" = existing-agent && test "$(gork)" = fixture-grok && test -f /opt/grok/bin/grok.shared
DOCKER
} | docker build --network none --no-cache --progress=plain -
