#!/usr/bin/env bash
# Run as the bench user against a previously built developer image.
set -euo pipefail
export OPENSPEC_TELEMETRY=0
export DO_NOT_TRACK=1
expected_open='2.5.0'
expected_spec='1.5.1'

check_version() {
    local name="$1" expected="$2" actual
    actual="$("$name" --version)" || {
        printf 'Cannot run %s --version\n' "$name" >&2
        return 1
    }
    if [[ "$actual" != "$expected" ]]; then
        printf 'Expected %s to report %s, got %s\n' "$name" "$expected" "$actual" >&2
        return 1
    fi
    printf 'PASS: %s reports %s\n' "$name" "$actual"
}

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
grep -Fq -- "@fission-ai/openspec@$expected_open" "$root/base-image/Dockerfile"
grep -Fq -- "@fission-ai/openspec@$expected_open" "$root/base-image/install-ai-clis.sh"
grep -Fq -- "specify-cli==$expected_spec" "$root/base-image/Dockerfile"

check_version openspec "$expected_open"
check_version specify "specify $expected_spec"
command -v setup-openspeckit
command -v speckit-worktree-enable
