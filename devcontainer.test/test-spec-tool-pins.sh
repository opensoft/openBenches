#!/usr/bin/env bash
# Exercise the image's actual version checks offline, including failed installs.
set -euo pipefail
cd "$(dirname "$0")/.."
dev=devBenches/base-image
{
    cat <<'FIXTURE'
set -eu
uv() { [ "$*" = 'tool install --python-preference system specify-cli==1.5.1' ] && [ "$fault" != uv ]; }
npm() { [ "$*" = 'install -g @fission-ai/openspec@2.5.0' ] && [ "$fault" != npm ]; }
specify() {
    [ "$fault" != specify ] || return 1
    if [ "$fault" = old-specify ]; then echo 'specify 0.0.1'; else echo 'specify 1.5.1'; fi
}
openspec() {
    [ "$fault" != openspec ] || return 1
    if [ "$fault" = old-openspec ]; then echo '1.0.0'; else echo '2.5.0'; fi
}
install_pair() {
FIXTURE
    sed -n '/^RUN mkdir -p \/opt\/uv\/tools /,/^$/ { s/^RUN //; p; }' "$dev/Dockerfile"
    cat <<'FIXTURE'
}
fault=none
install_pair
for fault in uv npm specify openspec old-specify old-openspec; do
    if install_pair >/dev/null; then
        echo "The version gate accepted $fault" >&2
        exit 1
    fi
done
echo "PASS: exact packages accepted and six install or version failures rejected"
FIXTURE
} | docker run --rm -i --network none ubuntu:24.04 bash
