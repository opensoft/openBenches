#!/usr/bin/env bash

set -euo pipefail

TEST_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
WORKBENCH_ROOT="$(cd -- "$TEST_DIR/../.." && pwd -P)"
SETUP_SCRIPT="$WORKBENCH_ROOT/devBenches/base-image/files/openspeckit/setup-openspeckit"
WORKTREE_ENABLE_SCRIPT="$WORKBENCH_ROOT/devBenches/base-image/files/speckit-worktree/speckit-worktree-enable"
WORKTREE_TEMPLATE_ROOT="$WORKBENCH_ROOT/devBenches/base-image/files/speckit-worktree/templates"
COMMAND_TEMPLATE_ROOT="$WORKBENCH_ROOT/devBenches/base-image/files/claude/commands/opsx"
if [[ ! -f "$SETUP_SCRIPT" ]]; then
    SETUP_SCRIPT="/usr/local/bin/setup-openspeckit"
fi
if [[ ! -f "$WORKTREE_ENABLE_SCRIPT" ]]; then
    WORKTREE_ENABLE_SCRIPT="/usr/local/bin/speckit-worktree-enable"
fi
if [[ ! -d "$WORKTREE_TEMPLATE_ROOT" ]]; then
    WORKTREE_TEMPLATE_ROOT="/usr/local/share/speckit-worktree/templates"
fi
if [[ ! -d "$COMMAND_TEMPLATE_ROOT" ]]; then
    COMMAND_TEMPLATE_ROOT="/etc/skel/.claude/commands/opsx"
fi

TMPDIR_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_ROOT"' EXIT

FIXTURE_HOME="$TMPDIR_ROOT/home"
AGENT_PROTOCOL_ROOT="$TMPDIR_ROOT/agent-protocol"
REPO_DIR="$TMPDIR_ROOT/repo"
REPO_SKILL_PATH="$REPO_DIR/.agents/skills/ct"
EXPLORE_COMMAND="$REPO_DIR/.claude/commands/opsx/explore.md"
APPLY_COMMAND="$REPO_DIR/.claude/commands/opsx/apply.md"
PROPOSE_COMMAND="$REPO_DIR/.claude/commands/opsx/propose.md"
REGISTRY_PATH="$REPO_DIR/.specify/extensions/.registry"
EXTENSION_MANIFEST="$REPO_DIR/.specify/extensions/git/extension.yml"
WORKFLOW_PROTOCOL="$AGENT_PROTOCOL_ROOT/protocols/openspec-speckit-workflow.md"
BOOTSTRAP_PROTOCOL="$AGENT_PROTOCOL_ROOT/protocols/project-agent-bootstrap.md"
FIRST_SNAPSHOT="$TMPDIR_ROOT/first.snapshot"
SECOND_SNAPSHOT="$TMPDIR_ROOT/second.snapshot"
FIRST_MODE_SNAPSHOT="$TMPDIR_ROOT/first-mode.snapshot"
SECOND_MODE_SNAPSHOT="$TMPDIR_ROOT/second-mode.snapshot"
FIRST_LOG="$TMPDIR_ROOT/first.log"
SECOND_LOG="$TMPDIR_ROOT/second.log"

failures=0

pass() {
    printf 'PASS: %s\n' "$1"
}

fail() {
    printf 'FAIL: %s\n' "$1"
    failures=$((failures + 1))
}

assert_file() {
    local path="$1"
    local label="$2"
    if [[ -f "$path" ]]; then
        pass "$label"
    else
        fail "$label: missing $path"
    fi
}

assert_contains() {
    local path="$1"
    local needle="$2"
    local label="$3"
    if [[ -f "$path" ]] && grep -Fq -- "$needle" "$path"; then
        pass "$label"
    else
        fail "$label: $path does not contain $needle"
    fi
}

assert_not_contains() {
    local path="$1"
    local needle="$2"
    local label="$3"
    if [[ -f "$path" ]] && ! grep -Fq -- "$needle" "$path"; then
        pass "$label"
    else
        fail "$label: $path contains $needle"
    fi
}

assert_equal() {
    local actual="$1"
    local expected="$2"
    local label="$3"
    if [[ "$actual" == "$expected" ]]; then
        pass "$label"
    else
        fail "$label: expected $expected, got $actual"
    fi
}

assert_regular_directory() {
    local path="$1"
    local label="$2"
    if [[ -d "$path" && ! -L "$path" ]]; then
        pass "$label"
    else
        fail "$label: expected regular directory at $path"
    fi
}

assert_not_exists() {
    local path="$1"
    local label="$2"
    if [[ ! -e "$path" && ! -L "$path" ]]; then
        pass "$label"
    else
        fail "$label: unexpected path $path"
    fi
}

assert_mode() {
    local path="$1"
    local expected="$2"
    local label="$3"
    if [[ -e "$path" ]]; then
        assert_equal "$(stat -c '%a' "$path")" "$expected" "$label"
    else
        fail "$label: missing $path"
    fi
}

snapshot_repo() {
    local repo="$1"
    (
        cd "$repo"
        while IFS= read -r -d '' path; do
            sha256sum "$path"
        done < <(find . -path './.git' -prune -o -type f -print0 | sort -z)
    )
}

snapshot_repo_modes() {
    local repo="$1"
    (
        cd "$repo"
        find . -path './.git' -prune -o \( -type d -o -type f -o -type l \) -printf '%m %y %p %l\n' | sort
    )
}

workflow_path_count() {
    local workflow="$1"
    local expected_path="$2"
    awk -v expected="      - $expected_path" \
        '$0 == expected { count++ } END { print count + 0 }' \
        "$workflow"
}

workflow_event_path_count() {
    local workflow="$1"
    local event="$2"
    local expected_path="$3"
    awk -v event="$event" -v expected="      - $expected_path" '
        $0 == "  " event ":" {
            in_event = 1
            in_paths = 0
            next
        }
        in_event && $0 ~ /^  [^[:space:]]/ {
            in_event = 0
            in_paths = 0
        }
        in_event && $0 == "    paths:" {
            in_paths = 1
            next
        }
        in_paths && $0 ~ /^    [^[:space:]]/ {
            in_paths = 0
        }
        in_paths && $0 == expected { count++ }
        END { print count + 0 }
    ' "$workflow"
}

frontmatter_name() {
    local source="$1"
    awk '
        NR == 1 && $0 == "---" {
            in_frontmatter = 1
            next
        }
        in_frontmatter && $0 == "---" { exit }
        in_frontmatter && $0 ~ /^name:[[:space:]]*/ {
            sub(/^name:[[:space:]]*/, "")
            print
            exit
        }
    ' "$source"
}

CLARIFY_SKILL_WORKFLOW_PATH='base-image/files/claude/skills/speckit-clarify/SKILL.md'
PHANTOM_CLARIFY_SKILL_WORKFLOW_PATH='devBenches/base-image/files/claude/skills/speckit-clarify/SKILL.md'
CLARIFY_SKILL_SOURCE="$WORKBENCH_ROOT/$CLARIFY_SKILL_WORKFLOW_PATH"
BASH_WORKFLOW="$WORKBENCH_ROOT/.github/workflows/speckit-git-bash.yml"
POWERSHELL_WORKFLOW="$WORKBENCH_ROOT/.github/workflows/speckit-git-powershell.yml"

printf '%s\n' 'Given: source workflow files are available together or absent from an installed harness'
if [[ ! -e "$BASH_WORKFLOW" && ! -e "$POWERSHELL_WORKFLOW" ]]; then
    printf '%s\n' 'SKIP: source workflow files unavailable in the installed test harness'
elif [[ ! -f "$BASH_WORKFLOW" || ! -f "$POWERSHELL_WORKFLOW" ]]; then
    fail 'source workflow contract requires both workflow files when either is available'
else
    assert_file "$CLARIFY_SKILL_SOURCE" 'published clarify skill source exists'
    if [[ -f "$CLARIFY_SKILL_SOURCE" ]]; then
        assert_equal \
            "$(frontmatter_name "$CLARIFY_SKILL_SOURCE")" \
            'speckit-clarify' \
            'published clarify skill frontmatter has the expected machine identity'
    fi
    printf '%s\n' 'Then: each workflow filters clarify-skill changes for push and pull requests'
    for workflow in "$BASH_WORKFLOW" "$POWERSHELL_WORKFLOW"; do
        workflow_name="${workflow##*/}"
        assert_equal \
            "$(workflow_path_count "$workflow" "$CLARIFY_SKILL_WORKFLOW_PATH")" \
            2 \
            "$workflow_name contains exactly two clarify-skill path filters"
        assert_equal \
            "$(workflow_event_path_count "$workflow" push "$CLARIFY_SKILL_WORKFLOW_PATH")" \
            1 \
            "$workflow_name filters clarify-skill changes in push.paths"
        assert_equal \
            "$(workflow_event_path_count "$workflow" pull_request "$CLARIFY_SKILL_WORKFLOW_PATH")" \
            1 \
            "$workflow_name filters clarify-skill changes in pull_request.paths"
        assert_equal \
            "$(workflow_path_count "$workflow" "$PHANTOM_CLARIFY_SKILL_WORKFLOW_PATH")" \
            0 \
            "$workflow_name contains no phantom clarify-skill path filters"
    done
fi

printf '%s\n' 'Given: the compatibility alias and a recording setup-openspeckit sibling'
ALIAS_INSTALL_DIR="$TMPDIR_ROOT/alias-install/bin"
ALIAS_DECOY_DIR="$TMPDIR_ROOT/alias-decoy/bin"
ALIAS_REPO="$TMPDIR_ROOT/alias repo with spaces"
ALIAS_ARGV_LOG="$TMPDIR_ROOT/alias-argv.json"
ALIAS_STDOUT="$TMPDIR_ROOT/alias.stdout"
ALIAS_STDERR="$TMPDIR_ROOT/alias.stderr"
mkdir -p "$ALIAS_INSTALL_DIR" "$ALIAS_DECOY_DIR" "$ALIAS_REPO/.specify"
cp "$WORKTREE_ENABLE_SCRIPT" "$ALIAS_INSTALL_DIR/speckit-worktree-enable"
cat > "$ALIAS_INSTALL_DIR/setup-openspeckit" <<'PY'
#!/usr/bin/env python3
import json
import os
import sys

if sys.argv[1:] == ["--help"]:
    print("sibling setup help stdout")
    print("sibling setup help stderr", file=sys.stderr)
    raise SystemExit(0)

with open(os.environ["DELEGATE_ARGV_LOG"], "w", encoding="utf-8") as stream:
    json.dump(sys.argv[1:], stream)
print("sibling setup stdout")
print("sibling setup stderr", file=sys.stderr)
raise SystemExit(int(os.environ.get("DELEGATE_EXIT_STATUS", "0")))
PY
cat > "$ALIAS_DECOY_DIR/setup-openspeckit" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'PATH decoy setup must not run'
exit 99
EOF
chmod 0755 \
    "$ALIAS_INSTALL_DIR/speckit-worktree-enable" \
    "$ALIAS_INSTALL_DIR/setup-openspeckit" \
    "$ALIAS_DECOY_DIR/setup-openspeckit"
printf '%s\n' 'alias repository sentinel' > "$ALIAS_REPO/.specify/sentinel.txt"
git init -q "$ALIAS_REPO"

printf '%s\n' 'When: the alias receives successful arguments containing spaces'
if PATH="$ALIAS_DECOY_DIR:/usr/bin:/bin" \
    DELEGATE_ARGV_LOG="$ALIAS_ARGV_LOG" \
    DELEGATE_EXIT_STATUS=0 \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    "$ALIAS_INSTALL_DIR/speckit-worktree-enable" \
        --repo "$ALIAS_REPO" \
        --base-branch 'release branch with spaces' \
        --worktree-root '../worktree root with spaces' \
        > "$ALIAS_STDOUT" 2> "$ALIAS_STDERR"; then
    pass 'compatibility alias delegates a successful invocation'
else
    fail 'compatibility alias delegates a successful invocation'
fi

printf '%s\n' 'Then: the installed sibling receives exact arguments and owns all publication'
if python3 - "$ALIAS_ARGV_LOG" "$ALIAS_REPO" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as stream:
    actual = json.load(stream)
expected = [
    "--repo",
    sys.argv[2],
    "--base-branch",
    "release branch with spaces",
    "--worktree-root",
    "../worktree root with spaces",
]
raise SystemExit(0 if actual == expected else 1)
PY
then
    pass 'compatibility alias preserves every argument including values with spaces'
else
    fail 'compatibility alias preserves every argument including values with spaces'
fi
assert_equal "$(<"$ALIAS_STDOUT")" 'sibling setup stdout' 'compatibility alias propagates sibling stdout'
assert_equal "$(<"$ALIAS_STDERR")" 'sibling setup stderr' 'compatibility alias propagates sibling stderr'
assert_not_exists "$ALIAS_REPO/.specify/extensions" 'compatibility alias performs no independent Speckit publication'
assert_not_exists "$ALIAS_REPO/.agents" 'compatibility alias performs no independent Agents publication'
assert_not_exists "$ALIAS_REPO/.claude" 'compatibility alias performs no independent Claude publication'
assert_not_exists "$ALIAS_REPO/.codex" 'compatibility alias performs no independent Codex publication'
assert_contains "$ALIAS_REPO/.specify/sentinel.txt" 'alias repository sentinel' 'compatibility alias leaves repository sentinel content unchanged'

printf '%s\n' 'When: the sibling writes both streams and exits with a failure status'
if PATH="$ALIAS_DECOY_DIR:/usr/bin:/bin" \
    DELEGATE_ARGV_LOG="$ALIAS_ARGV_LOG" \
    DELEGATE_EXIT_STATUS=37 \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    "$ALIAS_INSTALL_DIR/speckit-worktree-enable" --repo "$ALIAS_REPO" \
        > "$ALIAS_STDOUT" 2> "$ALIAS_STDERR"; then
    ALIAS_FAILURE_STATUS=0
else
    ALIAS_FAILURE_STATUS=$?
fi
assert_equal "$ALIAS_FAILURE_STATUS" 37 'compatibility alias propagates sibling failure status'
assert_equal "$(<"$ALIAS_STDOUT")" 'sibling setup stdout' 'compatibility alias preserves failure stdout'
assert_equal "$(<"$ALIAS_STDERR")" 'sibling setup stderr' 'compatibility alias preserves failure stderr'

printf '%s\n' 'When: --help is requested through the alias'
if PATH="$ALIAS_DECOY_DIR:/usr/bin:/bin" \
    "$ALIAS_INSTALL_DIR/speckit-worktree-enable" --help \
        > "$ALIAS_STDOUT" 2> "$ALIAS_STDERR"; then
    pass 'compatibility alias propagates sibling --help status'
else
    fail 'compatibility alias propagates sibling --help status'
fi
assert_equal "$(<"$ALIAS_STDOUT")" 'sibling setup help stdout' 'compatibility alias delegates --help stdout'
assert_equal "$(<"$ALIAS_STDERR")" 'sibling setup help stderr' 'compatibility alias delegates --help stderr'
assert_not_contains "$ALIAS_STDOUT" 'PATH decoy' 'compatibility alias resolves setup-openspeckit beside itself instead of through PATH'

printf '%s\n' 'Given: an installed alias beside the canonical setup and checked-in worktree templates'
CANONICAL_ALIAS_INSTALL_DIR="$TMPDIR_ROOT/canonical-alias-install/bin"
CANONICAL_ALIAS_HOME="$TMPDIR_ROOT/canonical-alias-home"
CANONICAL_ALIAS_PROTOCOL_ROOT="$TMPDIR_ROOT/canonical-alias-protocol"
CANONICAL_ALIAS_REPO="$TMPDIR_ROOT/canonical alias repo with spaces"
mkdir -p "$CANONICAL_ALIAS_INSTALL_DIR" "$CANONICAL_ALIAS_HOME" "$CANONICAL_ALIAS_REPO"
cp "$WORKTREE_ENABLE_SCRIPT" "$CANONICAL_ALIAS_INSTALL_DIR/speckit-worktree-enable"
cp "$SETUP_SCRIPT" "$CANONICAL_ALIAS_INSTALL_DIR/setup-openspeckit"
chmod 0755 \
    "$CANONICAL_ALIAS_INSTALL_DIR/speckit-worktree-enable" \
    "$CANONICAL_ALIAS_INSTALL_DIR/setup-openspeckit"
git init -q "$CANONICAL_ALIAS_REPO"

printf '%s\n' 'When: the compatibility alias bootstraps the repository through its canonical sibling'
if HOME="$CANONICAL_ALIAS_HOME" \
    AGENT_PROTOCOL_ROOT="$CANONICAL_ALIAS_PROTOCOL_ROOT" \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
    "$CANONICAL_ALIAS_INSTALL_DIR/speckit-worktree-enable" \
        --repo "$CANONICAL_ALIAS_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-global-agent-pointers \
        --no-repo-agent-pointers \
        --preserve-readmes \
        --no-skill-links \
        --no-skill-shape-blocks \
        > "$TMPDIR_ROOT/canonical-alias.log" 2>&1; then
    pass 'compatibility alias reaches canonical setup-openspeckit'
else
    fail 'compatibility alias reaches canonical setup-openspeckit'
    cat "$TMPDIR_ROOT/canonical-alias.log"
fi

printf '%s\n' 'Then: canonical setup installs all three speckit-git-validate overlays through the alias'
for overlay_mapping in '.agents:agents' '.claude:claude' '.codex:codex'; do
    repo_agent_dir="${overlay_mapping%%:*}"
    template_agent_dir="${overlay_mapping##*:}"
    overlay_source="$WORKTREE_TEMPLATE_ROOT/$template_agent_dir/skills/speckit-git-validate/SKILL.md"
    overlay_destination="$CANONICAL_ALIAS_REPO/$repo_agent_dir/skills/speckit-git-validate/SKILL.md"
    assert_file "$overlay_destination" "alias installs validator overlay: $repo_agent_dir"
    if cmp -s "$overlay_source" "$overlay_destination"; then
        pass "alias installs exact checked-in validator overlay: $repo_agent_dir"
    else
        fail "alias installs exact checked-in validator overlay: $repo_agent_dir"
    fi
done

printf '%s\n' 'Given: the alias targets a repository whose .specify is a symlink to external sentinel data'
ALIAS_UNSAFE_REPO="$TMPDIR_ROOT/alias-unsafe-repo"
ALIAS_UNSAFE_EXTERNAL="$TMPDIR_ROOT/alias-unsafe-external"
ALIAS_UNSAFE_BEFORE="$TMPDIR_ROOT/alias-unsafe.before"
ALIAS_UNSAFE_AFTER="$TMPDIR_ROOT/alias-unsafe.after"
ALIAS_UNSAFE_MODES_BEFORE="$TMPDIR_ROOT/alias-unsafe-modes.before"
ALIAS_UNSAFE_MODES_AFTER="$TMPDIR_ROOT/alias-unsafe-modes.after"
mkdir -p "$ALIAS_UNSAFE_REPO" "$ALIAS_UNSAFE_EXTERNAL/nested"
printf 'external alias sentinel\000\377\n' > "$ALIAS_UNSAFE_EXTERNAL/sentinel.bin"
printf '%s\n' 'nested alias sentinel' > "$ALIAS_UNSAFE_EXTERNAL/nested/sentinel.txt"
chmod 0700 "$ALIAS_UNSAFE_EXTERNAL"
chmod 0710 "$ALIAS_UNSAFE_EXTERNAL/nested"
chmod 0600 "$ALIAS_UNSAFE_EXTERNAL/sentinel.bin"
chmod 0640 "$ALIAS_UNSAFE_EXTERNAL/nested/sentinel.txt"
ln -s "$ALIAS_UNSAFE_EXTERNAL" "$ALIAS_UNSAFE_REPO/.specify"
git init -q "$ALIAS_UNSAFE_REPO"
snapshot_repo "$ALIAS_UNSAFE_EXTERNAL" > "$ALIAS_UNSAFE_BEFORE"
snapshot_repo_modes "$ALIAS_UNSAFE_EXTERNAL" > "$ALIAS_UNSAFE_MODES_BEFORE"

printf '%s\n' 'When: the alias delegates bootstrap against the symlinked .specify directory'
if HOME="$CANONICAL_ALIAS_HOME" \
    AGENT_PROTOCOL_ROOT="$CANONICAL_ALIAS_PROTOCOL_ROOT" \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
    "$CANONICAL_ALIAS_INSTALL_DIR/speckit-worktree-enable" \
        --repo "$ALIAS_UNSAFE_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-global-agent-pointers \
        --no-repo-agent-pointers \
        --preserve-readmes \
        --no-skill-links \
        > "$TMPDIR_ROOT/alias-unsafe.log" 2>&1; then
    fail 'compatibility alias rejects a symlinked .specify directory'
else
    pass 'compatibility alias rejects a symlinked .specify directory'
fi

printf '%s\n' 'Then: delegated no-follow rejection preserves external bytes, types, and modes'
snapshot_repo "$ALIAS_UNSAFE_EXTERNAL" > "$ALIAS_UNSAFE_AFTER"
snapshot_repo_modes "$ALIAS_UNSAFE_EXTERNAL" > "$ALIAS_UNSAFE_MODES_AFTER"
assert_contains "$TMPDIR_ROOT/alias-unsafe.log" 'symlink leaf' 'alias no-follow rejection identifies symlinked .specify'
if [[ -L "$ALIAS_UNSAFE_REPO/.specify" ]]; then
    pass 'alias no-follow rejection preserves the .specify symlink type'
else
    fail 'alias no-follow rejection changes the .specify symlink type'
fi
if cmp -s "$ALIAS_UNSAFE_BEFORE" "$ALIAS_UNSAFE_AFTER"; then
    pass 'alias no-follow rejection preserves external sentinel bytes'
else
    fail 'alias no-follow rejection changes external sentinel bytes'
fi
if cmp -s "$ALIAS_UNSAFE_MODES_BEFORE" "$ALIAS_UNSAFE_MODES_AFTER"; then
    pass 'alias no-follow rejection preserves external path types and modes'
else
    fail 'alias no-follow rejection changes external path types or modes'
fi

printf '%s\n' 'Given: an isolated HOME, protocol root, and checked-in template roots'
mkdir -p \
    "$FIXTURE_HOME/.claude/skills/ct" \
    "$FIXTURE_HOME/.codex/skills/ct" \
    "$FIXTURE_HOME/.agents/skills/ct" \
    "$REPO_DIR"

for skill_home in .claude .codex .agents; do
    skill_root="$FIXTURE_HOME/$skill_home/skills"
    mkdir -p \
        "$skill_root/ct/bin" \
        "$skill_root/speckit-clarify" \
        "$skill_root/speckit-specify" \
        "$skill_root/speckit-git-feature" \
        "$skill_root/speckit-git-validate" \
        "$skill_root/claude-session-driver" \
        "$skill_root/speckit-claude-driver"
    printf '%s\n' 'fixture skill' > "$skill_root/ct/SKILL.md"
    printf '%s\n' 'fixture: yaml' > "$skill_root/ct/config.yaml"
    printf '%s\n' 'fixture: yml' > "$skill_root/ct/config.yml"
    printf '%s\n' '{"fixture": "json"}' > "$skill_root/ct/config.json"
    printf '%s\n' 'fixture text' > "$skill_root/ct/notes.txt"
    printf '%s\n' 'fixture binary data' > "$skill_root/ct/bin/data.bin"
    printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "skill script ran"' > "$skill_root/ct/bin/run.sh"
    printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "extensionless runner ran"' > "$skill_root/ct/bin/runner"
    chmod 0777 \
        "$skill_root/ct" \
        "$skill_root/ct/bin" \
        "$skill_root/ct/bin/run.sh" \
        "$skill_root/ct/bin/runner"
    chmod 0777 \
        "$skill_root/ct/SKILL.md" \
        "$skill_root/ct/config.yaml" \
        "$skill_root/ct/config.yml" \
        "$skill_root/ct/config.json"
    chmod 0666 \
        "$skill_root/ct/notes.txt" \
        "$skill_root/ct/bin/data.bin"

    printf '%s\n' 'GLOBAL SKILL MUST NOT OVERRIDE WORKTREE OVERLAY' > "$skill_root/speckit-specify/SKILL.md"
    printf '%s\n' 'GLOBAL SKILL MUST NOT OVERRIDE WORKTREE OVERLAY' > "$skill_root/speckit-git-feature/SKILL.md"
    printf '%s\n' 'GLOBAL STALE VALIDATOR MUST NOT OVERRIDE WORKTREE OVERLAY' > "$skill_root/speckit-git-validate/SKILL.md"

    cat > "$skill_root/speckit-clarify/SKILL.md" <<'EOF'
---
description: Ask up to 5 highly targeted clarification questions.
---
Generate a prioritized queue of candidate clarification questions (maximum 5).
- Maximum of 5 total questions across the whole session.
- Use 2–5 distinct, mutually exclusive options.
- Constrain short answers to "Answer in <=5 words".
- If more than 5 categories remain unresolved, select the top 5.
- Present EXACTLY ONE question at a time.
- Stop when you reach 5 asked questions.
- Total asked questions ≤ 5.
- Never exceed 5 total asked questions.
EOF

    printf '%s\n' 'DANGEROUS DRIVER MUST NOT BE COPIED' > "$skill_root/claude-session-driver/SKILL.md"
    printf '%s\n' 'DANGEROUS DRIVER MUST NOT BE COPIED' > "$skill_root/speckit-claude-driver/SKILL.md"

    for action in apply-change archive-change explore propose; do
        mkdir -p "$skill_root/openspec-$action"
        printf '%s\n' 'DIRECT OPEN SPEC IMPLEMENTATION MUST NOT BE COPIED' > "$skill_root/openspec-$action/SKILL.md"
    done
done

printf '%s\n' '# Fixture Repository' 'hand-written content must survive bootstrap' > "$REPO_DIR/AGENTS.md"
mkdir -p "$REPO_DIR/.agents/skills" "$REPO_DIR/.specify/extensions"
ln -s "$FIXTURE_HOME/.agents/skills/ct" "$REPO_SKILL_PATH"
printf '%s\n' \
    '{' \
    '  "extensions": {' \
    '    "git": {' \
    '      "enabled": true,' \
    '      "manifest_hash": "sha256:stale"' \
    '    }' \
    '  }' \
    '}' > "$REGISTRY_PATH"

if [[ -L "$REPO_SKILL_PATH" && "$(readlink "$REPO_SKILL_PATH")" == "$FIXTURE_HOME/.agents/skills/ct" ]]; then
    pass 'Given fixture has a host-absolute repo-local skill symlink'
else
    fail 'Given fixture has a host-absolute repo-local skill symlink'
fi

git init -q "$REPO_DIR"

export HOME="$FIXTURE_HOME"
export AGENT_PROTOCOL_ROOT
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT"
export OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT"
export PATH="/usr/bin:/bin"

printf '%s\n' 'When: bootstrap runs with flags that avoid external initialization and global mutations'
BOOTSTRAP_FLAGS=(
    --repo "$REPO_DIR"
    --skip-init
    --no-speckit-registration
    --no-global-agent-pointers
    --no-skill-shape-blocks
)

if ! python3 "$SETUP_SCRIPT" "${BOOTSTRAP_FLAGS[@]}" > "$FIRST_LOG" 2>&1; then
    printf '%s\n' 'FAIL: first bootstrap invocation failed:'
    cat "$FIRST_LOG"
    exit 1
fi

printf '%s\n' 'Then: generated pointers use relocatable paths and preserve repository content'
POINTER_FILES=(
    AGENTS.md
    CLAUDE.md
    CODEBUDDY.md
    GEMINI.md
    IFLOW.md
    KIMI.md
    QODER.md
    QWEN.md
    SHAI.md
    TABNINE.md
    .augment/rules/specify-rules.md
    .cursor/rules/specify-rules.mdc
    .github/copilot-instructions.md
    .junie/AGENTS.md
    .kilocode/rules/specify-rules.md
    .roo/rules/specify-rules.md
    .trae/rules/project_rules.md
    .vibe/agents/specify-agents.md
    .windsurf/rules/specify-rules.md
    openspec/README.md
    .specify/README.md
)

for pointer_file in "${POINTER_FILES[@]}"; do
    pointer_path="$REPO_DIR/$pointer_file"
    assert_file "$pointer_path" "generated pointer exists: $pointer_file"
    assert_contains "$pointer_path" '${AGENT_PROTOCOL_ROOT:-$HOME/.agents}' "pointer uses portable protocol root fallback: $pointer_file"
    assert_not_contains "$pointer_path" "$FIXTURE_HOME" "pointer omits fixture absolute HOME: $pointer_file"
    assert_not_contains "$pointer_path" "$AGENT_PROTOCOL_ROOT" "pointer omits fixture protocol root: $pointer_file"
done

assert_contains \
    "$REPO_DIR/AGENTS.md" \
    'hand-written content must survive bootstrap' \
    'hand-written content outside markers is preserved'
assert_file "$REPO_DIR/openspec/config.yaml" 'OpenSpec config exists'
assert_contains "$REPO_DIR/openspec/config.yaml" 'schema: spec-driven' 'OpenSpec config selects spec-driven schema'
assert_file "$REPO_DIR/.claude/commands/opsx/apply.md" 'command template comes from isolated template root'
assert_file "$WORKFLOW_PROTOCOL" 'generated workflow protocol exists'
assert_contains "$WORKFLOW_PROTOCOL" 'specs/NNN-*' 'workflow protocol uses the canonical one-feature handoff path'
assert_contains "$WORKFLOW_PROTOCOL" 'git status -sb' 'workflow protocol checks root checkout status before specify'
assert_contains "$WORKFLOW_PROTOCOL" 'git branch --show-current' 'workflow protocol checks the root checkout branch before specify'
assert_contains "$WORKFLOW_PROTOCOL" 'NNN-feature-name' 'workflow protocol reserves canonical feature creation for Speckit'
assert_contains "$WORKFLOW_PROTOCOL" '**The main session — Fable, or Opus 5.5 or later at xhigh effort**' 'workflow protocol admits Opus 5.5 or later at xhigh effort as the main session'
assert_contains "$WORKFLOW_PROTOCOL" 'echo $CLAUDE_EFFORT' 'workflow protocol tells the main session how to verify its effort'
assert_not_contains "$WORKFLOW_PROTOCOL" '- **Fable** (the main session) thinks and orchestrates only' 'workflow protocol no longer carries the Fable-only main-session rule'
assert_contains "$WORKFLOW_PROTOCOL" '### Build Tiers' 'workflow protocol carries the Speckit build tiers'
assert_contains "$WORKFLOW_PROTOCOL" '`[H]` runs on `haiku-xhigh`, `[S]` on `sonnet-xhigh`, `[O]` on `opus-xhigh`.' 'workflow protocol names the agent definition of each build tier'
assert_contains "$WORKFLOW_PROTOCOL" 'A task fails when its verify command fails, when its diff touches a file outside its `files:` list, or when the writer reports doubt or a block.' 'workflow protocol defines a failed build task'
assert_contains "$WORKFLOW_PROTOCOL" 'Escalation is `[H]` → `[S]` → `[O]`, one attempt at each tier; when `[O]` fails, stop and send the task back to `/speckit-plan` or `/speckit-clarify` with a short failure record.' 'workflow protocol carries the escalation ladder'
assert_not_contains "$WORKFLOW_PROTOCOL" 'Delegate via the Agent tool with explicit `model` overrides' 'workflow protocol no longer tells build dispatch to pass a model override'
assert_contains "$WORKFLOW_PROTOCOL" 'A repository with no `## Governed invariants` section gets no `[H]` tasks; its tasks are `[S]` at least.' 'workflow protocol gives no [H] task to a repository without a Governed invariants section'
assert_contains "$WORKFLOW_PROTOCOL" '**Fail loud.**' 'workflow protocol carries the fail-loud paragraph in the build tiers'
assert_contains "$WORKFLOW_PROTOCOL" '`CLAUDE_CODE_DISABLE_REFUSAL_FALLBACK=1`' 'workflow protocol names the variable that turns the classifier model fallback off'
assert_contains "$WORKFLOW_PROTOCOL" 'The 2026-10-12 decision to leave the fallback open is superseded.' 'workflow protocol supersedes the decision to leave the fallback open'
assert_contains "$WORKFLOW_PROTOCOL" 'deliberately not used to block the fallback, because flagged work would' 'workflow protocol keeps the superseded availableModels decision as history'
assert_contains "$WORKFLOW_PROTOCOL" 'and a configured `fallbackModel` chain: "When a' 'workflow protocol names the fallbackModel chain among the switch paths the transcript check guards'
assert_contains "$WORKFLOW_PROTOCOL" 'models in order, and the subagent continues on the model that accepts the' 'workflow protocol quotes the docs on a subagent whose request fails over'
assert_contains "$WORKFLOW_PROTOCOL" '`claude-agent-model-record`' 'workflow protocol names the agent-model-record hook as the documented model record'
assert_contains "$WORKFLOW_PROTOCOL" '`echo "${CLAUDE_CODE_DISABLE_REFUSAL_FALLBACK-unset}"` must print `1`' 'workflow protocol makes dispatch check that the refusal fallback is off'
assert_contains "$WORKFLOW_PROTOCOL" '#### Refusals' 'workflow protocol carries the Refusals subsection of the build tiers'
assert_contains "$WORKFLOW_PROTOCOL" 'never retried at the same tier' 'workflow protocol never retries a refusal at the same tier'
assert_contains "$WORKFLOW_PROTOCOL" '#### Without subagents' 'workflow protocol carries the Without subagents subsection of the build tiers'
assert_not_contains "$WORKFLOW_PROTOCOL" 'Pinning alone is not enough.' 'workflow protocol no longer carries the pre-fail-loud fallback paragraph'
assert_contains "$WORKFLOW_PROTOCOL" 'three-leg project); the assembly root' 'workflow protocol reads the Governed invariants section in the code tree root, not the assembly root'
assert_contains "$WORKFLOW_PROTOCOL" '## Triad Feature Amendments' 'workflow protocol carries the Triad Feature Amendments section'
assert_contains "$WORKFLOW_PROTOCOL" '### Two layers and existing authority' 'workflow protocol carries the triad two-layers subsection'
assert_contains "$WORKFLOW_PROTOCOL" '### Current instructions and durable amendment records' 'workflow protocol carries the triad current-instructions subsection'
assert_contains "$WORKFLOW_PROTOCOL" '### One final reconciliation and project landing' 'workflow protocol carries the triad final-reconciliation subsection'
assert_contains "$WORKFLOW_PROTOCOL" '### Single repository to triad migration' 'workflow protocol carries the triad migration subsection'
assert_contains "$WORKFLOW_PROTOCOL" '### Manual adoption and automation limits' 'workflow protocol carries the triad adoption-limits subsection'
assert_contains "$WORKFLOW_PROTOCOL" '### Parking and resuming a feature' 'workflow protocol carries the parking and resuming subsection'
assert_contains "$WORKFLOW_PROTOCOL" '| full `openspec/` (proposals, canonical specs, archive) | repo root | spec leg: `<spec>/openspec/` |' 'workflow protocol placement table carries the full openspec row'
assert_contains "$WORKFLOW_PROTOCOL" '| optional feature amendment records | `features/<NNN-feature>/openspec/` | code feature worktree: `features/<NNN-feature>/openspec/` |' 'workflow protocol placement table carries the feature amendment records row'
assert_contains "$WORKFLOW_PROTOCOL" 'Run full proposal operations at the canonical OpenSpec owner: the repo root' 'workflow protocol carries the full proposal operations paragraph'
assert_contains "$WORKFLOW_PROTOCOL" 'Newer OpenSpec versions also support explicit registered-store selection with' 'workflow protocol carries the registered-store selection sentence'
assert_contains "$WORKFLOW_PROTOCOL" '**The Triad is the preferred shape.**' 'workflow protocol carries the Triad preference paragraph'
assert_contains "$WORKFLOW_PROTOCOL" 'the shape stays elective and confers nothing, and a single repository is' 'workflow protocol states the posture beside the preference'
assert_contains "$WORKFLOW_PROTOCOL" '**Advise a single repository once.**' 'workflow protocol carries the once-per-session advisory paragraph'
assert_contains "$WORKFLOW_PROTOCOL" 'It is silent only in these cases. No other class of repository, such as an' 'workflow protocol carries the advisory exemptions'
assert_contains "$WORKFLOW_PROTOCOL" '`kind: single-repository-record`. That file is optional and never owed,' 'workflow protocol carries the optional staying-single record'
assert_file "$BOOTSTRAP_PROTOCOL" 'generated bootstrap protocol exists'
assert_contains "$BOOTSTRAP_PROTOCOL" '`.claude/skills`, `.codex/skills`, and `.agents/skills`' 'bootstrap protocol describes the repo-local skill homes'
assert_not_contains "$BOOTSTRAP_PROTOCOL" 'skills links' 'bootstrap protocol does not describe repo-local skills as links'
assert_contains "$BOOTSTRAP_PROTOCOL" '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:START -->' 'bootstrap protocol names the Model Routing marker pair in its idempotency fence'
assert_contains "$BOOTSTRAP_PROTOCOL" '**The workspace config.**' 'bootstrap protocol carries the workspace config paragraph'
assert_contains "$BOOTSTRAP_PROTOCOL" '## Managed Skill Blocks' 'bootstrap protocol carries the Managed Skill Blocks section'
assert_contains "$BOOTSTRAP_PROTOCOL" '### The Model Routing Block' 'bootstrap protocol carries the Model Routing Block subsection'
assert_contains "$BOOTSTRAP_PROTOCOL" 'The installer does not bake the block in.' 'bootstrap protocol says the installer reads the Model Routing block from the protocol root instead of baking it in'
assert_contains "$BOOTSTRAP_PROTOCOL" '## Non-Triad Advisory' 'bootstrap protocol carries the Non-Triad Advisory section'
assert_contains "$BOOTSTRAP_PROTOCOL" 'bootstrap (`make bootstrap`) stays schema-neutral and gives no advisory.' 'bootstrap protocol keeps openRepoShape'"'"'s project bootstrap silent'
assert_contains "$BOOTSTRAP_PROTOCOL" '### Model Routing block (2026-10-15)' 'bootstrap protocol carries the Model Routing block script-status entry'
assert_contains "$BOOTSTRAP_PROTOCOL" '### Non-Triad advisory (2026-10-06)' 'bootstrap protocol carries the Non-Triad advisory script-status entry'
assert_contains "$BOOTSTRAP_PROTOCOL" '### Adopted feature amendment workflow (2026-10-04)' 'bootstrap protocol carries the feature amendment workflow script-status entry'
assert_contains "$BOOTSTRAP_PROTOCOL" '### Earlier bootstrap delivery' 'bootstrap protocol carries the earlier-delivery script-status entry'
assert_contains "$AGENT_PROTOCOL_ROOT/AGENTS.md" 'canonical `openspec/` content and Speckit `specs/` live in the spec leg;' 'global entrypoint carries the live shape bullet placement'
assert_contains "$AGENT_PROTOCOL_ROOT/AGENTS.md" 'The Triad (three-leg) is preferred, elective and confers nothing: in a' 'global entrypoint carries the Triad preference with its posture'
assert_file "$EXPLORE_COMMAND" 'generated explore command exists'
if [[ -f "$EXPLORE_COMMAND" ]] && grep -Eiq 'executable work.{0,80}exclusively.{0,80}specs/<feature>/tasks\.md' "$EXPLORE_COMMAND"; then
    pass 'explore routes executable work exclusively to Speckit tasks'
else
    fail 'explore routes executable work exclusively to Speckit tasks'
fi
assert_contains "$EXPLORE_COMMAND" 'governance/handoff milestones only' 'explore limits OpenSpec tasks to governance handoff'
assert_not_contains "$EXPLORE_COMMAND" '| New work identified | `tasks.md` |' 'explore rejects direct OpenSpec task routing'
assert_file "$APPLY_COMMAND" 'generated apply command exists'
assert_contains "$APPLY_COMMAND" 'Only the lead may edit the linked Speckit `tasks.md`' 'apply reserves the shared task ledger for the lead'
assert_contains "$APPLY_COMMAND" 'Do not edit the linked Speckit `tasks.md`' 'apply forbids teammate writes to the shared task ledger'
assert_contains "$APPLY_COMMAND" 'completed task IDs, changed files, tests run, and blockers' 'apply requires structured teammate evidence'
assert_contains "$APPLY_COMMAND" 'verify each package result before marking' 'apply requires lead verification before task completion'
assert_contains "$APPLY_COMMAND" 'Only the lead may edit or check off the linked Speckit `tasks.md`' 'apply guardrails reserve task edits and checkoffs for the lead'
assert_not_contains "$APPLY_COMMAND" 'Each agent only checks off its own assigned Speckit tasks' 'apply contains no teammate task-checkoff contradiction'
assert_file "$PROPOSE_COMMAND" 'generated propose command exists'
assert_not_contains "$PROPOSE_COMMAND" '/opsx:analyze' 'propose recommends only installed OPSX commands'
assert_file "$EXTENSION_MANIFEST" 'installed Git extension manifest exists'
assert_file "$REGISTRY_PATH" 'extension registry exists'
FRESH_GIT_CONFIG="$REPO_DIR/.specify/extensions/git/git-config.yml"
assert_file "$FRESH_GIT_CONFIG" 'newly copied Git overlay config exists'
assert_contains "$FRESH_GIT_CONFIG" 'branch_numbering: sequential' 'newly copied Git overlay uses sequential numbering'
assert_contains "$FRESH_GIT_CONFIG" 'checkout_mode: worktree' 'newly copied Git overlay uses worktree checkout mode'
assert_contains "$FRESH_GIT_CONFIG" 'base_branch: main' 'newly copied Git overlay uses the resolved base branch'
assert_contains "$FRESH_GIT_CONFIG" 'worktree_root: ../repo-worktrees' 'newly copied Git overlay uses the repository worktree root'

EXTENSION_DIGEST="$(sha256sum "$EXTENSION_MANIFEST")"
EXTENSION_DIGEST="${EXTENSION_DIGEST%% *}"
EXPECTED_MANIFEST_HASH="sha256:$EXTENSION_DIGEST"
if REGISTRY_MANIFEST_HASH="$(
    python3 - "$REGISTRY_PATH" 2>/dev/null <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as registry_file:
    registry = json.load(registry_file)

print(registry["extensions"]["git"]["manifest_hash"])
PY
)"; then
    assert_equal "$REGISTRY_MANIFEST_HASH" "$EXPECTED_MANIFEST_HASH" 'registry Git manifest hash matches installed manifest'
else
    fail 'registry Git manifest hash is readable JSON'
fi

for skill_home in .claude .codex .agents; do
    skill_path="$REPO_DIR/$skill_home/skills/ct"
    assert_regular_directory "$skill_path" "skill is a regular directory: $skill_home"
    assert_file "$skill_path/SKILL.md" "skill contents are copied: $skill_home"
    assert_mode "$skill_path" 755 "copied skill directory is portable: $skill_home"
    assert_mode "$skill_path/bin" 755 "copied nested skill directory is portable: $skill_home"
    for declarative_file in SKILL.md config.yaml config.yml config.json; do
        assert_mode "$skill_path/$declarative_file" 644 "copied executable-source declarative file normalizes to 0644: $skill_home/$declarative_file"
    done
    assert_mode "$skill_path/notes.txt" 644 "copied non-declarative file is portable: $skill_home/notes.txt"
    assert_mode "$skill_path/bin/data.bin" 644 "copied nested non-executable file is portable: $skill_home/bin/data.bin"
    assert_mode "$skill_path/bin/run.sh" 755 "copied executable script mode is portable: $skill_home/bin/run.sh"
    assert_mode "$skill_path/bin/runner" 755 "copied extensionless executable mode is portable: $skill_home/bin/runner"
    if [[ -x "$skill_path/bin/run.sh" ]]; then
        pass "copied executable script stays executable: $skill_home"
    else
        fail "copied executable script stays executable: $skill_home"
    fi
    assert_equal "$("$skill_path/bin/run.sh")" 'skill script ran' "copied executable script runs: $skill_home"
    assert_equal "$("$skill_path/bin/runner")" 'extensionless runner ran' "copied extensionless executable runs: $skill_home"

    clarify_path="$REPO_DIR/$skill_home/skills/speckit-clarify/SKILL.md"
    assert_file "$clarify_path" "clarify skill is copied: $skill_home"
    assert_contains "$clarify_path" 'up to 25 highly targeted clarification questions' "clarify description uses shared quota: $skill_home"
    assert_contains "$clarify_path" 'maximum 25' "clarify queue uses shared quota: $skill_home"
    assert_contains "$clarify_path" 'Maximum of 25 total questions' "clarify session uses shared quota: $skill_home"
    assert_contains "$clarify_path" 'If more than 25 categories remain unresolved, select the top 25' "clarify prioritization uses shared quota: $skill_home"
    assert_contains "$clarify_path" 'Present EXACTLY ONE question at a time' "clarify asks one question at a time: $skill_home"
    assert_contains "$clarify_path" 'reach 25 asked questions' "clarify stop condition uses shared quota: $skill_home"
    assert_contains "$clarify_path" 'Total asked questions ≤ 25' "clarify validation uses shared quota: $skill_home"
    assert_contains "$clarify_path" 'Never exceed 25 total asked questions' "clarify behavior rule uses shared quota: $skill_home"
    assert_contains "$clarify_path" '2–5 distinct, mutually exclusive options' "clarify preserves option-count limit: $skill_home"
    assert_contains "$clarify_path" 'Answer in <=5 words' "clarify preserves answer-length limit: $skill_home"

    assert_not_exists "$REPO_DIR/$skill_home/skills/claude-session-driver" "Claude session driver is excluded: $skill_home"
    assert_not_exists "$REPO_DIR/$skill_home/skills/speckit-claude-driver" "Speckit Claude driver is excluded: $skill_home"
done

printf '%s\n' 'Given: a fresh repository and a current Specify CLI without --ai-skills'
FRESH_INIT_REPO="$TMPDIR_ROOT/fresh-init-repo"
FRESH_INIT_BIN="$TMPDIR_ROOT/fresh-init-bin"
FRESH_INIT_LOG="$TMPDIR_ROOT/fresh-init.log"
mkdir -p "$FRESH_INIT_REPO" "$FRESH_INIT_BIN"
cat > "$FRESH_INIT_BIN/specify" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$FRESH_INIT_LOG"
for argument in "$@"; do
    if [[ "$argument" == '--ai-skills' ]]; then
        printf '%s\n' 'No such option: --ai-skills' >&2
        exit 2
    fi
done
mkdir -p .specify/templates .claude
printf '%s\n' '{"integration":"claude"}' > .specify/init-options.json
printf '%s\n' '{"integration":"claude"}' > .specify/integration.json
printf '%s\n' '# Spec template' > .specify/templates/spec-template.md
printf '%s\n' '# Agent instructions' > .claude/AGENTS.md
EOF
chmod 0755 "$FRESH_INIT_BIN/specify"
git init -q "$FRESH_INIT_REPO"

printf '%s\n' 'When: bootstrap initializes the fresh repository with a supported current Specify CLI'
if PATH="$FRESH_INIT_BIN:/usr/bin:/bin" FRESH_INIT_LOG="$FRESH_INIT_LOG" python3 "$SETUP_SCRIPT" \
    --repo "$FRESH_INIT_REPO" \
    --integration claude \
    --no-speckit-registration \
    --no-worktrees \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/fresh-init-bootstrap.log" 2>&1; then
    pass 'fresh bootstrap accepts a current Specify CLI'
else
    fail 'fresh bootstrap accepts a current Specify CLI'
    cat "$TMPDIR_ROOT/fresh-init-bootstrap.log"
fi

printf '%s\n' 'Then: initialization preserves supported arguments and creates expected outputs'
assert_file "$FRESH_INIT_LOG" 'fresh bootstrap records the Specify invocation'
assert_not_contains "$FRESH_INIT_LOG" '--ai-skills' 'fresh bootstrap does not pass the removed Specify option'
for preserved_argument in --here --force --integration --script sh --ignore-agent-tools; do
    assert_contains "$FRESH_INIT_LOG" "$preserved_argument" "fresh bootstrap preserves Specify argument: $preserved_argument"
done
assert_file "$FRESH_INIT_REPO/.specify/init-options.json" 'fresh initialization creates init options'
assert_file "$FRESH_INIT_REPO/.specify/integration.json" 'fresh initialization creates integration state'
assert_file "$FRESH_INIT_REPO/.specify/templates/spec-template.md" 'fresh initialization creates expected template'
assert_file "$FRESH_INIT_REPO/.claude/AGENTS.md" 'fresh initialization creates expected integration output'

printf '%s\n' 'Given: a stock-like Git overlay whose feature script has legacy compatibility markers but whose helper lacks load_git_worktrees'
STOCK_OVERLAY_REPO="$TMPDIR_ROOT/stock-overlay-repo"
STOCK_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/stock-overlay-protocol"
STOCK_GIT_OVERLAY="$STOCK_OVERLAY_REPO/.specify/extensions/git"
mkdir -p "$STOCK_GIT_OVERLAY"
cp -a "$WORKTREE_TEMPLATE_ROOT/specify/extensions/git/." "$STOCK_GIT_OVERLAY/"
cat > "$STOCK_GIT_OVERLAY/scripts/bash/git-common.sh" <<'EOF'
#!/usr/bin/env bash
has_git() {
    command -v git >/dev/null 2>&1
}
EOF
git init -q "$STOCK_OVERLAY_REPO"

printf '%s\n' 'When: bootstrap runs normally without --force against the incompatible stock-like overlay'
export AGENT_PROTOCOL_ROOT="$STOCK_OVERLAY_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" \
    --repo "$STOCK_OVERLAY_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/stock-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: stock-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/stock-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: normal setup replaces every managed file with the complete checked-in Git overlay'
STOCK_OVERLAY_MISMATCHES=0
while IFS= read -r -d '' overlay_source; do
    overlay_relative_path="${overlay_source#"$WORKTREE_TEMPLATE_ROOT/specify/extensions/git/"}"
    if ! cmp -s "$overlay_source" "$STOCK_GIT_OVERLAY/$overlay_relative_path"; then
        printf 'FAIL: normal setup did not restore managed Git overlay file: %s\n' "$overlay_relative_path"
        STOCK_OVERLAY_MISMATCHES=$((STOCK_OVERLAY_MISMATCHES + 1))
    fi
done < <(find "$WORKTREE_TEMPLATE_ROOT/specify/extensions/git" -type f -print0)
assert_equal "$STOCK_OVERLAY_MISMATCHES" 0 'normal setup restores the complete checked-in Git overlay without --force'
assert_contains \
    "$STOCK_GIT_OVERLAY/scripts/bash/git-common.sh" \
    'load_git_worktrees()' \
    'normal setup restores the helper required by create-new-feature.sh'

printf '%s\n' '# repository-specific complete overlay customization' >> "$STOCK_GIT_OVERLAY/scripts/bash/git-common.sh"
if ! python3 "$SETUP_SCRIPT" \
    --repo "$STOCK_OVERLAY_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/custom-complete-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: complete customized overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/custom-complete-overlay.log"
    exit 1
fi
assert_contains \
    "$STOCK_GIT_OVERLAY/scripts/bash/git-common.sh" \
    'repository-specific complete overlay customization' \
    'normal setup preserves a structurally complete customized Git overlay'

printf '%s\n' 'Given: an existing Git workflow config with customized top-level values, comments, and nested YAML'
CUSTOM_GIT_CONFIG="$STOCK_GIT_OVERLAY/git-config.yml"
CUSTOM_GIT_CONFIG_BEFORE="$TMPDIR_ROOT/custom-git-config.before"
cat > "$CUSTOM_GIT_CONFIG" <<'EOF'
# repository-specific Git workflow configuration
branch_numbering: timestamp
branch_template: "{author}/{number}-{slug}"
branch_prefix: "teams/{app}"
checkout_mode: branch
base_branch: integration
worktree_root: ../custom-worktrees
repository_extension: retained
nested_extension:
  enabled: true
EOF
cp "$CUSTOM_GIT_CONFIG" "$CUSTOM_GIT_CONFIG_BEFORE"

printf '%s\n' 'When: bootstrap reruns normally without Git workflow overrides'
if ! python3 "$SETUP_SCRIPT" \
    --repo "$STOCK_OVERLAY_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/custom-git-config.log" 2>&1; then
    printf '%s\n' 'FAIL: customized Git workflow config bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/custom-git-config.log"
    exit 1
fi

printf '%s\n' 'Then: every customized value and the original YAML shape survive the normal rerun'
if cmp -s "$CUSTOM_GIT_CONFIG_BEFORE" "$CUSTOM_GIT_CONFIG"; then
    pass 'normal rerun preserves the complete customized Git workflow config'
else
    fail 'normal rerun changes the customized Git workflow config'
fi

printf '%s\n' 'When: bootstrap reruns with explicit base branch and worktree root overrides'
if ! python3 "$SETUP_SCRIPT" \
    --repo "$STOCK_OVERLAY_REPO" \
    --skip-init \
    --base-branch release \
    --worktree-root ../release-worktrees \
    --no-speckit-registration \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/overridden-git-config.log" 2>&1; then
    printf '%s\n' 'FAIL: overridden Git workflow config bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/overridden-git-config.log"
    exit 1
fi

printf '%s\n' 'Then: explicit overrides change only their respective Git workflow values'
assert_contains "$CUSTOM_GIT_CONFIG" 'branch_numbering: timestamp' 'explicit overrides preserve customized branch numbering'
assert_contains "$CUSTOM_GIT_CONFIG" 'branch_template: "{author}/{number}-{slug}"' 'explicit overrides preserve customized branch template'
assert_contains "$CUSTOM_GIT_CONFIG" 'branch_prefix: "teams/{app}"' 'explicit overrides preserve customized branch prefix'
assert_contains "$CUSTOM_GIT_CONFIG" 'checkout_mode: branch' 'explicit overrides preserve customized checkout mode'
assert_contains "$CUSTOM_GIT_CONFIG" 'base_branch: release' 'explicit base branch overrides the customized value'
assert_contains "$CUSTOM_GIT_CONFIG" 'worktree_root: ../release-worktrees' 'explicit worktree root overrides the customized value'
assert_contains "$CUSTOM_GIT_CONFIG" '# repository-specific Git workflow configuration' 'explicit overrides preserve comments'
assert_contains "$CUSTOM_GIT_CONFIG" 'repository_extension: retained' 'explicit overrides preserve unknown top-level values'
assert_contains "$CUSTOM_GIT_CONFIG" '  enabled: true' 'explicit overrides preserve nested YAML'

printf '%s\n' 'Given: an existing Git workflow config missing the required worktree keys'
INCOMPLETE_GIT_CONFIG_REPO="$TMPDIR_ROOT/incomplete-git-config-repo"
INCOMPLETE_GIT_CONFIG_PROTOCOL_ROOT="$TMPDIR_ROOT/incomplete-git-config-protocol"
INCOMPLETE_GIT_OVERLAY="$INCOMPLETE_GIT_CONFIG_REPO/.specify/extensions/git"
mkdir -p "$INCOMPLETE_GIT_OVERLAY"
cp -a "$WORKTREE_TEMPLATE_ROOT/specify/extensions/git/." "$INCOMPLETE_GIT_OVERLAY/"
cat > "$INCOMPLETE_GIT_OVERLAY/git-config.yml" <<'EOF'
# incomplete repository-specific Git workflow configuration
branch_template: "{app}/{number}-{slug}"
branch_prefix: feature
repository_extension: retained
nested_extension:
  enabled: true
EOF
GIT_MASTER=1 git init -q -b fixture-base "$INCOMPLETE_GIT_CONFIG_REPO"
GIT_MASTER=1 git -C "$INCOMPLETE_GIT_CONFIG_REPO" \
    -c user.name='Bootstrap Test' \
    -c user.email='bootstrap-test@example.invalid' \
    commit -q --allow-empty -m 'fixture base'

printf '%s\n' 'When: bootstrap reruns without overrides against the incomplete Git workflow config'
export AGENT_PROTOCOL_ROOT="$INCOMPLETE_GIT_CONFIG_PROTOCOL_ROOT"
if ! python3 "$SETUP_SCRIPT" \
    --repo "$INCOMPLETE_GIT_CONFIG_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/incomplete-git-config.log" 2>&1; then
    printf '%s\n' 'FAIL: incomplete Git workflow config bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/incomplete-git-config.log"
    exit 1
fi

printf '%s\n' 'Then: missing required keys receive defaults while existing YAML content survives'
INCOMPLETE_GIT_CONFIG="$INCOMPLETE_GIT_OVERLAY/git-config.yml"
assert_contains "$INCOMPLETE_GIT_CONFIG" 'branch_numbering: sequential' 'missing branch numbering receives the sequential default'
assert_contains "$INCOMPLETE_GIT_CONFIG" 'checkout_mode: worktree' 'missing checkout mode receives the worktree default'
assert_contains "$INCOMPLETE_GIT_CONFIG" 'base_branch: fixture-base' 'missing base branch receives the resolved repository default'
assert_contains "$INCOMPLETE_GIT_CONFIG" 'worktree_root: ../incomplete-git-config-repo-worktrees' 'missing worktree root receives the repository default'
assert_contains "$INCOMPLETE_GIT_CONFIG" 'branch_template: "{app}/{number}-{slug}"' 'missing-key initialization preserves branch template'
assert_contains "$INCOMPLETE_GIT_CONFIG" 'branch_prefix: feature' 'missing-key initialization preserves branch prefix'
assert_contains "$INCOMPLETE_GIT_CONFIG" 'repository_extension: retained' 'missing-key initialization preserves unknown top-level values'
assert_contains "$INCOMPLETE_GIT_CONFIG" '  enabled: true' 'missing-key initialization preserves nested YAML'

OPEN_SPEC_SKILLS=(
    'apply-change:apply'
    'archive-change:archive'
    'explore:explore'
    'propose:propose'
)
for skill_home in .claude .codex .agents; do
    if [[ "$skill_home" == '.claude' ]]; then
        command_prefix='../../commands/opsx'
    else
        command_prefix='../../../.claude/commands/opsx'
    fi
    for skill_mapping in "${OPEN_SPEC_SKILLS[@]}"; do
        skill_name="${skill_mapping%%:*}"
        action="${skill_mapping##*:}"
        wrapper="$REPO_DIR/$skill_home/skills/openspec-$skill_name/SKILL.md"
        assert_file "$wrapper" "OpenSpec skill wrapper exists: $skill_home/$action"
        assert_contains "$wrapper" "$command_prefix/$action.md" "OpenSpec wrapper uses portable canonical path: $skill_home/$action"
        assert_contains "$wrapper" 'source workflow' "OpenSpec wrapper names the command as source workflow: $skill_home/$action"
        assert_contains "$wrapper" 'Do not execute implementation tasks from OpenSpec artifacts' "OpenSpec wrapper rejects OpenSpec executable task authority: $skill_home/$action"
        assert_not_contains "$wrapper" 'DIRECT OPEN SPEC IMPLEMENTATION MUST NOT BE COPIED' "OpenSpec wrapper does not copy stale implementation: $skill_home/$action"
    done
done

snapshot_repo "$REPO_DIR" > "$FIRST_SNAPSHOT"
snapshot_repo_modes "$REPO_DIR" > "$FIRST_MODE_SNAPSHOT"

if ! python3 "$SETUP_SCRIPT" "${BOOTSTRAP_FLAGS[@]}" > "$SECOND_LOG" 2>&1; then
    printf '%s\n' 'FAIL: second bootstrap invocation failed:'
    cat "$SECOND_LOG"
    exit 1
fi

snapshot_repo "$REPO_DIR" > "$SECOND_SNAPSHOT"
snapshot_repo_modes "$REPO_DIR" > "$SECOND_MODE_SNAPSHOT"

if cmp -s "$FIRST_SNAPSHOT" "$SECOND_SNAPSHOT"; then
    pass 'second bootstrap preserves repository file hashes'
else
    fail 'second bootstrap changes repository file hashes'
fi

if cmp -s "$FIRST_MODE_SNAPSHOT" "$SECOND_MODE_SNAPSHOT"; then
    pass 'second bootstrap preserves repository modes'
else
    fail 'second bootstrap changes repository modes'
fi

assert_equal "$(grep -Fc '<!-- OPENSPEC-SPECKIT-GLOBAL:START -->' "$REPO_DIR/AGENTS.md")" 1 'second bootstrap keeps one managed start marker'
assert_equal "$(grep -Fc '<!-- OPENSPEC-SPECKIT-GLOBAL:END -->' "$REPO_DIR/AGENTS.md")" 1 'second bootstrap keeps one managed end marker'
assert_contains "$REPO_DIR/AGENTS.md" 'hand-written content must survive bootstrap' 'second bootstrap preserves content outside managed markers'

printf '%s\n' 'Given: a generated OpenSpec wrapper is replaced by a repository customization'
CUSTOM_WRAPPER="$REPO_DIR/.codex/skills/openspec-propose/SKILL.md"
printf '%s\n' 'repository-specific OpenSpec proposal customization' > "$CUSTOM_WRAPPER"

printf '%s\n' 'When: bootstrap reruns without --force'
if ! python3 "$SETUP_SCRIPT" "${BOOTSTRAP_FLAGS[@]}" > "$TMPDIR_ROOT/custom-wrapper.log" 2>&1; then
    printf '%s\n' 'FAIL: customized-wrapper bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/custom-wrapper.log"
    exit 1
fi

printf '%s\n' 'Then: the repository customization is preserved'
assert_contains "$CUSTOM_WRAPPER" 'repository-specific OpenSpec proposal customization' 'normal rerun preserves customized OpenSpec skill'
assert_not_contains "$CUSTOM_WRAPPER" 'source workflow' 'normal rerun does not replace customized OpenSpec skill'

printf '%s\n' 'When: bootstrap reruns with --force'
if ! python3 "$SETUP_SCRIPT" "${BOOTSTRAP_FLAGS[@]}" --force > "$TMPDIR_ROOT/forced-wrapper.log" 2>&1; then
    printf '%s\n' 'FAIL: forced customized-wrapper bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/forced-wrapper.log"
    exit 1
fi

printf '%s\n' 'Then: the governed wrapper is restored'
assert_contains "$CUSTOM_WRAPPER" '../../../.claude/commands/opsx/propose.md' '--force restores the portable canonical command path'
assert_contains "$CUSTOM_WRAPPER" 'source workflow' '--force restores the governed OpenSpec wrapper'
assert_not_contains "$CUSTOM_WRAPPER" 'repository-specific OpenSpec proposal customization' '--force removes the repository customization'

for overlay_mapping in \
    '.agents:agents' \
    '.claude:claude' \
    '.codex:codex'; do
    repo_agent_dir="${overlay_mapping%%:*}"
    template_agent_dir="${overlay_mapping##*:}"
    for overlay_skill in speckit-specify speckit-git-feature speckit-git-validate; do
        overlay_source="$WORKTREE_TEMPLATE_ROOT/$template_agent_dir/skills/$overlay_skill/SKILL.md"
        overlay_destination="$REPO_DIR/$repo_agent_dir/skills/$overlay_skill/SKILL.md"
        if cmp -s "$overlay_source" "$overlay_destination"; then
            pass "--force preserves checked-in worktree overlay: $repo_agent_dir/$overlay_skill"
        else
            fail "--force replaced checked-in worktree overlay: $repo_agent_dir/$overlay_skill"
        fi
        assert_not_contains \
            "$overlay_destination" \
            'GLOBAL SKILL MUST NOT OVERRIDE WORKTREE OVERLAY' \
            "global skill does not override worktree overlay: $repo_agent_dir/$overlay_skill"
        assert_not_contains \
            "$overlay_destination" \
            'GLOBAL STALE VALIDATOR MUST NOT OVERRIDE WORKTREE OVERLAY' \
            "stale global validator does not override worktree overlay: $repo_agent_dir/$overlay_skill"
        if [[ "$overlay_skill" == 'speckit-git-validate' && "$repo_agent_dir" == '.codex' ]]; then
            assert_contains \
                "$overlay_destination" \
                '../../../.agents/skills/speckit-git-validate/SKILL.md' \
                'Codex validator delegates to the canonical Agents workflow'
        elif [[ "$overlay_skill" == 'speckit-git-validate' ]]; then
            assert_contains \
                "$overlay_destination" \
                "final path segment" \
                "validator supports namespaced feature branches: $repo_agent_dir"
            assert_contains \
                "$overlay_destination" \
                '.specify/feature.json' \
                "validator honors the authoritative feature mapping: $repo_agent_dir"
        fi
    done
done

printf '%s\n' 'Given: a repository whose openspec directory is a symlink to an external directory'
UNSAFE_SCAFFOLD_REPO="$TMPDIR_ROOT/unsafe-scaffold-repo"
UNSAFE_SCAFFOLD_PROTOCOL_ROOT="$TMPDIR_ROOT/unsafe-scaffold-protocol"
UNSAFE_SCAFFOLD_EXTERNAL_DIR="$TMPDIR_ROOT/unsafe-scaffold-external"
UNSAFE_SCAFFOLD_SNAPSHOT_BEFORE="$TMPDIR_ROOT/unsafe-scaffold.before"
UNSAFE_SCAFFOLD_SNAPSHOT_AFTER="$TMPDIR_ROOT/unsafe-scaffold.after"
UNSAFE_SCAFFOLD_MODES_BEFORE="$TMPDIR_ROOT/unsafe-scaffold-modes.before"
UNSAFE_SCAFFOLD_MODES_AFTER="$TMPDIR_ROOT/unsafe-scaffold-modes.after"
mkdir -p "$UNSAFE_SCAFFOLD_REPO" "$UNSAFE_SCAFFOLD_EXTERNAL_DIR"
printf '%s\n' 'external scaffold sentinel' > "$UNSAFE_SCAFFOLD_EXTERNAL_DIR/sentinel.txt"
ln -s "$UNSAFE_SCAFFOLD_EXTERNAL_DIR" "$UNSAFE_SCAFFOLD_REPO/openspec"
snapshot_repo "$UNSAFE_SCAFFOLD_EXTERNAL_DIR" > "$UNSAFE_SCAFFOLD_SNAPSHOT_BEFORE"
snapshot_repo_modes "$UNSAFE_SCAFFOLD_EXTERNAL_DIR" > "$UNSAFE_SCAFFOLD_MODES_BEFORE"

printf '%s\n' 'When: bootstrap runs with --skip-init against the symlinked openspec directory'
export AGENT_PROTOCOL_ROOT="$UNSAFE_SCAFFOLD_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$UNSAFE_SCAFFOLD_REPO" \
    --skip-init \
    --preserve-readmes \
    --no-speckit-registration \
    --no-worktrees \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/unsafe-scaffold.log" 2>&1; then
    fail 'bootstrap rejects a symlinked openspec scaffold directory'
else
    pass 'bootstrap rejects a symlinked openspec scaffold directory'
fi

printf '%s\n' 'Then: scaffold rejection leaves the external directory byte-for-byte unchanged'
snapshot_repo "$UNSAFE_SCAFFOLD_EXTERNAL_DIR" > "$UNSAFE_SCAFFOLD_SNAPSHOT_AFTER"
snapshot_repo_modes "$UNSAFE_SCAFFOLD_EXTERNAL_DIR" > "$UNSAFE_SCAFFOLD_MODES_AFTER"
assert_contains "$TMPDIR_ROOT/unsafe-scaffold.log" 'symlink parent' 'unsafe scaffold rejection identifies the symlinked parent'
assert_not_exists "$UNSAFE_SCAFFOLD_EXTERNAL_DIR/config.yaml" 'unsafe scaffold does not create external config.yaml'
if cmp -s "$UNSAFE_SCAFFOLD_SNAPSHOT_BEFORE" "$UNSAFE_SCAFFOLD_SNAPSHOT_AFTER"; then
    pass 'unsafe scaffold preserves external file paths and hashes'
else
    fail 'unsafe scaffold changes external file paths or hashes'
fi
if cmp -s "$UNSAFE_SCAFFOLD_MODES_BEFORE" "$UNSAFE_SCAFFOLD_MODES_AFTER"; then
    pass 'unsafe scaffold preserves external path types and modes'
else
    fail 'unsafe scaffold changes external path types or modes'
fi

printf '%s\n' 'Given: .specify is a symlink to an external directory and registration is enabled'
SYMLINK_SPECIFY_REPO="$TMPDIR_ROOT/symlink-specify-repo"
SYMLINK_SPECIFY_PROTOCOL_ROOT="$TMPDIR_ROOT/symlink-specify-protocol"
SYMLINK_SPECIFY_EXTERNAL_DIR="$TMPDIR_ROOT/symlink-specify-external"
SYMLINK_SPECIFY_BIN="$TMPDIR_ROOT/symlink-specify-bin"
SYMLINK_SPECIFY_SNAPSHOT_BEFORE="$TMPDIR_ROOT/symlink-specify.before"
SYMLINK_SPECIFY_SNAPSHOT_AFTER="$TMPDIR_ROOT/symlink-specify.after"
SYMLINK_SPECIFY_MODES_BEFORE="$TMPDIR_ROOT/symlink-specify-modes.before"
SYMLINK_SPECIFY_MODES_AFTER="$TMPDIR_ROOT/symlink-specify-modes.after"
mkdir -p \
    "$SYMLINK_SPECIFY_REPO" \
    "$SYMLINK_SPECIFY_EXTERNAL_DIR" \
    "$SYMLINK_SPECIFY_BIN"
printf '%s\n' 'external Speckit sentinel' > "$SYMLINK_SPECIFY_EXTERNAL_DIR/sentinel.txt"
printf '\377' > "$SYMLINK_SPECIFY_EXTERNAL_DIR/integration.json"
chmod 0700 "$SYMLINK_SPECIFY_EXTERNAL_DIR"
chmod 0600 \
    "$SYMLINK_SPECIFY_EXTERNAL_DIR/integration.json" \
    "$SYMLINK_SPECIFY_EXTERNAL_DIR/sentinel.txt"
ln -s "$SYMLINK_SPECIFY_EXTERNAL_DIR" "$SYMLINK_SPECIFY_REPO/.specify"
cat > "$SYMLINK_SPECIFY_BIN/specify" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'external registration mutation' > .specify/registration-mutated.txt
chmod 0777 .specify
chmod 0666 .specify/registration-mutated.txt
EOF
chmod 0755 "$SYMLINK_SPECIFY_BIN/specify"
git init -q "$SYMLINK_SPECIFY_REPO"
snapshot_repo "$SYMLINK_SPECIFY_EXTERNAL_DIR" > "$SYMLINK_SPECIFY_SNAPSHOT_BEFORE"
snapshot_repo_modes "$SYMLINK_SPECIFY_EXTERNAL_DIR" > "$SYMLINK_SPECIFY_MODES_BEFORE"

printf '%s\n' 'When: bootstrap runs registration with --skip-init'
export AGENT_PROTOCOL_ROOT="$SYMLINK_SPECIFY_PROTOCOL_ROOT"
if PATH="$SYMLINK_SPECIFY_BIN:/usr/bin:/bin" python3 "$SETUP_SCRIPT" \
    --repo "$SYMLINK_SPECIFY_REPO" \
    --skip-init \
    --preserve-readmes \
    --no-worktrees \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/symlink-specify.log" 2>&1; then
    fail 'bootstrap rejects a symlinked .specify registration parent'
else
    pass 'bootstrap rejects a symlinked .specify registration parent'
fi

printf '%s\n' 'Then: registration rejection occurs before external bytes, types, or modes change'
snapshot_repo "$SYMLINK_SPECIFY_EXTERNAL_DIR" > "$SYMLINK_SPECIFY_SNAPSHOT_AFTER"
snapshot_repo_modes "$SYMLINK_SPECIFY_EXTERNAL_DIR" > "$SYMLINK_SPECIFY_MODES_AFTER"
assert_contains "$TMPDIR_ROOT/symlink-specify.log" 'symlink leaf' 'symlinked .specify rejection identifies the symlink'
assert_not_contains "$TMPDIR_ROOT/symlink-specify.log" 'UnicodeDecodeError' 'symlinked .specify rejection precedes integration discovery'
if cmp -s "$SYMLINK_SPECIFY_SNAPSHOT_BEFORE" "$SYMLINK_SPECIFY_SNAPSHOT_AFTER"; then
    pass 'symlinked .specify preserves external file paths and hashes'
else
    fail 'symlinked .specify changes external file paths or hashes'
fi
if cmp -s "$SYMLINK_SPECIFY_MODES_BEFORE" "$SYMLINK_SPECIFY_MODES_AFTER"; then
    pass 'symlinked .specify preserves external path types and modes'
else
    fail 'symlinked .specify changes external path types or modes'
fi

for registration_descendant in extensions workflows; do
    printf 'Given: .specify is safe and .specify/%s is a symlink to an external directory\n' "$registration_descendant"
    SYMLINK_REGISTRATION_REPO="$TMPDIR_ROOT/symlink-registration-$registration_descendant-repo"
    SYMLINK_REGISTRATION_PROTOCOL_ROOT="$TMPDIR_ROOT/symlink-registration-$registration_descendant-protocol"
    SYMLINK_REGISTRATION_EXTERNAL_DIR="$TMPDIR_ROOT/symlink-registration-$registration_descendant-external"
    SYMLINK_REGISTRATION_BIN="$TMPDIR_ROOT/symlink-registration-$registration_descendant-bin"
    SYMLINK_REGISTRATION_SNAPSHOT_BEFORE="$TMPDIR_ROOT/symlink-registration-$registration_descendant.before"
    SYMLINK_REGISTRATION_SNAPSHOT_AFTER="$TMPDIR_ROOT/symlink-registration-$registration_descendant.after"
    SYMLINK_REGISTRATION_MODES_BEFORE="$TMPDIR_ROOT/symlink-registration-$registration_descendant-modes.before"
    SYMLINK_REGISTRATION_MODES_AFTER="$TMPDIR_ROOT/symlink-registration-$registration_descendant-modes.after"
    mkdir -p \
        "$SYMLINK_REGISTRATION_REPO/.specify" \
        "$SYMLINK_REGISTRATION_EXTERNAL_DIR" \
        "$SYMLINK_REGISTRATION_BIN"
    printf '%s\n' 'external registration sentinel' > "$SYMLINK_REGISTRATION_EXTERNAL_DIR/sentinel.txt"
    chmod 0700 "$SYMLINK_REGISTRATION_EXTERNAL_DIR"
    chmod 0600 "$SYMLINK_REGISTRATION_EXTERNAL_DIR/sentinel.txt"
    ln -s \
        "$SYMLINK_REGISTRATION_EXTERNAL_DIR" \
        "$SYMLINK_REGISTRATION_REPO/.specify/$registration_descendant"
    cat > "$SYMLINK_REGISTRATION_BIN/specify" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    extension) destination='.specify/extensions' ;;
    workflow) destination='.specify/workflows' ;;
    *) exit 2 ;;
esac
mkdir -p "$destination"
printf '%s\n' 'external registration mutation' > "$destination/registration-mutated.txt"
chmod 0777 "$destination"
chmod 0666 "$destination/registration-mutated.txt"
EOF
    chmod 0755 "$SYMLINK_REGISTRATION_BIN/specify"
    git init -q "$SYMLINK_REGISTRATION_REPO"
    snapshot_repo "$SYMLINK_REGISTRATION_EXTERNAL_DIR" > "$SYMLINK_REGISTRATION_SNAPSHOT_BEFORE"
    snapshot_repo_modes "$SYMLINK_REGISTRATION_EXTERNAL_DIR" > "$SYMLINK_REGISTRATION_MODES_BEFORE"

    printf 'When: bootstrap runs registration with --skip-init and symlinked .specify/%s\n' "$registration_descendant"
    export AGENT_PROTOCOL_ROOT="$SYMLINK_REGISTRATION_PROTOCOL_ROOT"
    if PATH="$SYMLINK_REGISTRATION_BIN:/usr/bin:/bin" python3 "$SETUP_SCRIPT" \
        --repo "$SYMLINK_REGISTRATION_REPO" \
        --skip-init \
        --preserve-readmes \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-global-agent-pointers > "$TMPDIR_ROOT/symlink-registration-$registration_descendant.log" 2>&1; then
        fail "bootstrap rejects a symlinked .specify/$registration_descendant registration descendant"
    else
        pass "bootstrap rejects a symlinked .specify/$registration_descendant registration descendant"
    fi

    printf 'Then: .specify/%s rejection occurs before external bytes, types, or modes change\n' "$registration_descendant"
    snapshot_repo "$SYMLINK_REGISTRATION_EXTERNAL_DIR" > "$SYMLINK_REGISTRATION_SNAPSHOT_AFTER"
    snapshot_repo_modes "$SYMLINK_REGISTRATION_EXTERNAL_DIR" > "$SYMLINK_REGISTRATION_MODES_AFTER"
    assert_contains \
        "$TMPDIR_ROOT/symlink-registration-$registration_descendant.log" \
        "symlink found at $SYMLINK_REGISTRATION_REPO/.specify/$registration_descendant" \
        "symlinked .specify/$registration_descendant rejection identifies the descendant"
    if cmp -s "$SYMLINK_REGISTRATION_SNAPSHOT_BEFORE" "$SYMLINK_REGISTRATION_SNAPSHOT_AFTER"; then
        pass "symlinked .specify/$registration_descendant preserves external file paths and hashes"
    else
        fail "symlinked .specify/$registration_descendant changes external file paths or hashes"
    fi
    if cmp -s "$SYMLINK_REGISTRATION_MODES_BEFORE" "$SYMLINK_REGISTRATION_MODES_AFTER"; then
        pass "symlinked .specify/$registration_descendant preserves external path types and modes"
    else
        fail "symlinked .specify/$registration_descendant changes external path types or modes"
    fi
done

printf '%s\n' 'Given: AGENTS.md is a symlink to an external file'
SYMLINK_AGENT_REPO="$TMPDIR_ROOT/symlink-agent-repo"
SYMLINK_AGENT_PROTOCOL_ROOT="$TMPDIR_ROOT/symlink-agent-protocol"
SYMLINK_AGENT_EXTERNAL_DIR="$TMPDIR_ROOT/symlink-agent-external"
SYMLINK_AGENT_EXTERNAL="$SYMLINK_AGENT_EXTERNAL_DIR/AGENTS.md"
SYMLINK_AGENT_SNAPSHOT_BEFORE="$TMPDIR_ROOT/symlink-agent.before"
SYMLINK_AGENT_SNAPSHOT_AFTER="$TMPDIR_ROOT/symlink-agent.after"
SYMLINK_AGENT_MODES_BEFORE="$TMPDIR_ROOT/symlink-agent-modes.before"
SYMLINK_AGENT_MODES_AFTER="$TMPDIR_ROOT/symlink-agent-modes.after"
mkdir -p "$SYMLINK_AGENT_REPO" "$SYMLINK_AGENT_EXTERNAL_DIR"
printf '%s\n' 'external agent instructions' > "$SYMLINK_AGENT_EXTERNAL"
ln -s "$SYMLINK_AGENT_EXTERNAL" "$SYMLINK_AGENT_REPO/AGENTS.md"
git init -q "$SYMLINK_AGENT_REPO"
snapshot_repo "$SYMLINK_AGENT_EXTERNAL_DIR" > "$SYMLINK_AGENT_SNAPSHOT_BEFORE"
snapshot_repo_modes "$SYMLINK_AGENT_EXTERNAL_DIR" > "$SYMLINK_AGENT_MODES_BEFORE"

printf '%s\n' 'When: bootstrap updates repository agent pointers'
export AGENT_PROTOCOL_ROOT="$SYMLINK_AGENT_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$SYMLINK_AGENT_REPO" \
    --skip-init \
    --preserve-readmes \
    --no-speckit-registration \
    --no-worktrees \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/symlink-agent.log" 2>&1; then
    fail 'bootstrap rejects a symlinked AGENTS.md leaf'
else
    pass 'bootstrap rejects a symlinked AGENTS.md leaf'
fi

printf '%s\n' 'Then: agent pointer rejection leaves the external file unchanged'
snapshot_repo "$SYMLINK_AGENT_EXTERNAL_DIR" > "$SYMLINK_AGENT_SNAPSHOT_AFTER"
snapshot_repo_modes "$SYMLINK_AGENT_EXTERNAL_DIR" > "$SYMLINK_AGENT_MODES_AFTER"
assert_contains "$TMPDIR_ROOT/symlink-agent.log" 'symlink leaf' 'symlinked AGENTS.md rejection identifies the symlink leaf'
if cmp -s "$SYMLINK_AGENT_SNAPSHOT_BEFORE" "$SYMLINK_AGENT_SNAPSHOT_AFTER"; then
    pass 'symlinked AGENTS.md preserves external file paths and hashes'
else
    fail 'symlinked AGENTS.md changes external file paths or hashes'
fi
if cmp -s "$SYMLINK_AGENT_MODES_BEFORE" "$SYMLINK_AGENT_MODES_AFTER"; then
    pass 'symlinked AGENTS.md preserves external path types and modes'
else
    fail 'symlinked AGENTS.md changes external path types or modes'
fi

printf '%s\n' 'Given: openspec/README.md is a symlink to an external file'
SYMLINK_README_REPO="$TMPDIR_ROOT/symlink-readme-repo"
SYMLINK_README_PROTOCOL_ROOT="$TMPDIR_ROOT/symlink-readme-protocol"
SYMLINK_README_EXTERNAL_DIR="$TMPDIR_ROOT/symlink-readme-external"
SYMLINK_README_EXTERNAL="$SYMLINK_README_EXTERNAL_DIR/README.md"
SYMLINK_README_SNAPSHOT_BEFORE="$TMPDIR_ROOT/symlink-readme.before"
SYMLINK_README_SNAPSHOT_AFTER="$TMPDIR_ROOT/symlink-readme.after"
SYMLINK_README_MODES_BEFORE="$TMPDIR_ROOT/symlink-readme-modes.before"
SYMLINK_README_MODES_AFTER="$TMPDIR_ROOT/symlink-readme-modes.after"
mkdir -p "$SYMLINK_README_REPO/openspec" "$SYMLINK_README_EXTERNAL_DIR"
printf '%s\n' 'external README content' > "$SYMLINK_README_EXTERNAL"
ln -s "$SYMLINK_README_EXTERNAL" "$SYMLINK_README_REPO/openspec/README.md"
git init -q "$SYMLINK_README_REPO"
snapshot_repo "$SYMLINK_README_EXTERNAL_DIR" > "$SYMLINK_README_SNAPSHOT_BEFORE"
snapshot_repo_modes "$SYMLINK_README_EXTERNAL_DIR" > "$SYMLINK_README_MODES_BEFORE"

printf '%s\n' 'When: bootstrap writes generated workflow READMEs'
export AGENT_PROTOCOL_ROOT="$SYMLINK_README_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$SYMLINK_README_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-worktrees \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/symlink-readme.log" 2>&1; then
    fail 'bootstrap rejects a symlinked generated README leaf'
else
    pass 'bootstrap rejects a symlinked generated README leaf'
fi

printf '%s\n' 'Then: README rejection leaves the external file unchanged'
snapshot_repo "$SYMLINK_README_EXTERNAL_DIR" > "$SYMLINK_README_SNAPSHOT_AFTER"
snapshot_repo_modes "$SYMLINK_README_EXTERNAL_DIR" > "$SYMLINK_README_MODES_AFTER"
assert_contains "$TMPDIR_ROOT/symlink-readme.log" 'symlink leaf' 'symlinked README rejection identifies the symlink leaf'
if cmp -s "$SYMLINK_README_SNAPSHOT_BEFORE" "$SYMLINK_README_SNAPSHOT_AFTER"; then
    pass 'symlinked README preserves external file paths and hashes'
else
    fail 'symlinked README changes external file paths or hashes'
fi
if cmp -s "$SYMLINK_README_MODES_BEFORE" "$SYMLINK_README_MODES_AFTER"; then
    pass 'symlinked README preserves external path types and modes'
else
    fail 'symlinked README changes external path types or modes'
fi

for scaffold_parent in changes specs; do
    printf 'Given: openspec/%s is a symlink to an external directory\n' "$scaffold_parent"
    NESTED_SCAFFOLD_REPO="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent-repo"
    NESTED_SCAFFOLD_PROTOCOL_ROOT="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent-protocol"
    NESTED_SCAFFOLD_EXTERNAL_DIR="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent-external"
    NESTED_SCAFFOLD_SNAPSHOT_BEFORE="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent.before"
    NESTED_SCAFFOLD_SNAPSHOT_AFTER="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent.after"
    NESTED_SCAFFOLD_MODES_BEFORE="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent-modes.before"
    NESTED_SCAFFOLD_MODES_AFTER="$TMPDIR_ROOT/nested-scaffold-$scaffold_parent-modes.after"
    mkdir -p "$NESTED_SCAFFOLD_REPO/openspec" "$NESTED_SCAFFOLD_EXTERNAL_DIR"
    printf '%s\n' 'external nested scaffold sentinel' > "$NESTED_SCAFFOLD_EXTERNAL_DIR/sentinel.txt"
    ln -s "$NESTED_SCAFFOLD_EXTERNAL_DIR" "$NESTED_SCAFFOLD_REPO/openspec/$scaffold_parent"
    git init -q "$NESTED_SCAFFOLD_REPO"
    snapshot_repo "$NESTED_SCAFFOLD_EXTERNAL_DIR" > "$NESTED_SCAFFOLD_SNAPSHOT_BEFORE"
    snapshot_repo_modes "$NESTED_SCAFFOLD_EXTERNAL_DIR" > "$NESTED_SCAFFOLD_MODES_BEFORE"

    printf 'When: bootstrap creates the nested OpenSpec %s scaffold\n' "$scaffold_parent"
    export AGENT_PROTOCOL_ROOT="$NESTED_SCAFFOLD_PROTOCOL_ROOT"
    if python3 "$SETUP_SCRIPT" \
        --repo "$NESTED_SCAFFOLD_REPO" \
        --preserve-readmes \
        --no-speckit-registration \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-global-agent-pointers > "$TMPDIR_ROOT/nested-scaffold-$scaffold_parent.log" 2>&1; then
        fail "bootstrap rejects a symlinked openspec/$scaffold_parent scaffold path"
    else
        pass "bootstrap rejects a symlinked openspec/$scaffold_parent scaffold path"
    fi

    printf 'Then: nested %s rejection leaves the external directory unchanged\n' "$scaffold_parent"
    snapshot_repo "$NESTED_SCAFFOLD_EXTERNAL_DIR" > "$NESTED_SCAFFOLD_SNAPSHOT_AFTER"
    snapshot_repo_modes "$NESTED_SCAFFOLD_EXTERNAL_DIR" > "$NESTED_SCAFFOLD_MODES_AFTER"
    assert_contains "$TMPDIR_ROOT/nested-scaffold-$scaffold_parent.log" 'symlink' "nested $scaffold_parent rejection identifies the symlink"
    if cmp -s "$NESTED_SCAFFOLD_SNAPSHOT_BEFORE" "$NESTED_SCAFFOLD_SNAPSHOT_AFTER"; then
        pass "nested $scaffold_parent preserves external file paths and hashes"
    else
        fail "nested $scaffold_parent changes external file paths or hashes"
    fi
    if cmp -s "$NESTED_SCAFFOLD_MODES_BEFORE" "$NESTED_SCAFFOLD_MODES_AFTER"; then
        pass "nested $scaffold_parent preserves external path types and modes"
    else
        fail "nested $scaffold_parent changes external path types or modes"
    fi
done

printf '%s\n' 'Given: openspec/config.yaml is a broken symlink to an external file'
BROKEN_CONFIG_REPO="$TMPDIR_ROOT/broken-config-repo"
BROKEN_CONFIG_PROTOCOL_ROOT="$TMPDIR_ROOT/broken-config-protocol"
BROKEN_CONFIG_EXTERNAL="$TMPDIR_ROOT/broken-config-external.yaml"
mkdir -p "$BROKEN_CONFIG_REPO/openspec"
ln -s "$BROKEN_CONFIG_EXTERNAL" "$BROKEN_CONFIG_REPO/openspec/config.yaml"
git init -q "$BROKEN_CONFIG_REPO"

printf '%s\n' 'When: bootstrap ensures the OpenSpec config'
export AGENT_PROTOCOL_ROOT="$BROKEN_CONFIG_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$BROKEN_CONFIG_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-global-agent-pointers \
    --no-skill-links \
    --no-worktrees > "$TMPDIR_ROOT/broken-config.log" 2>&1; then
    fail 'bootstrap rejects a broken OpenSpec config symlink'
else
    pass 'bootstrap rejects a broken OpenSpec config symlink'
fi

printf '%s\n' 'Then: config rejection leaves the external target absent'
assert_contains "$TMPDIR_ROOT/broken-config.log" 'symlink' 'broken config rejection identifies the symlink'
assert_not_exists "$BROKEN_CONFIG_EXTERNAL" 'broken config symlink does not create its external target'

printf '%s\n' 'Given: the Git extension registry is a symlink to an external JSON file'
SYMLINK_REGISTRY_REPO="$TMPDIR_ROOT/symlink-registry-repo"
SYMLINK_REGISTRY_PROTOCOL_ROOT="$TMPDIR_ROOT/symlink-registry-protocol"
SYMLINK_REGISTRY_EXTERNAL="$TMPDIR_ROOT/symlink-registry-external.json"
SYMLINK_REGISTRY_SNAPSHOT="$TMPDIR_ROOT/symlink-registry.snapshot"
mkdir -p "$SYMLINK_REGISTRY_REPO/.specify/extensions" "$SYMLINK_REGISTRY_REPO/openspec"
printf '%s\n' '{"extensions":{"git":{"enabled":true,"manifest_hash":"sha256:external"}}}' > "$SYMLINK_REGISTRY_EXTERNAL"
cp "$SYMLINK_REGISTRY_EXTERNAL" "$SYMLINK_REGISTRY_SNAPSHOT"
ln -s "$SYMLINK_REGISTRY_EXTERNAL" "$SYMLINK_REGISTRY_REPO/.specify/extensions/.registry"
printf '%s\n' 'schema: spec-driven' > "$SYMLINK_REGISTRY_REPO/openspec/config.yaml"
git init -q "$SYMLINK_REGISTRY_REPO"

printf '%s\n' 'When: bootstrap refreshes the Git extension manifest hash'
export AGENT_PROTOCOL_ROOT="$SYMLINK_REGISTRY_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$SYMLINK_REGISTRY_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-global-agent-pointers \
    --no-skill-links > "$TMPDIR_ROOT/symlink-registry.log" 2>&1; then
    fail 'bootstrap rejects a symlinked extension registry'
else
    pass 'bootstrap rejects a symlinked extension registry'
fi

printf '%s\n' 'Then: registry rejection leaves the external JSON unchanged'
assert_contains "$TMPDIR_ROOT/symlink-registry.log" 'symlink' 'symlinked registry rejection identifies the symlink'
if cmp -s "$SYMLINK_REGISTRY_SNAPSHOT" "$SYMLINK_REGISTRY_EXTERNAL"; then
    pass 'symlinked registry preserves the external JSON bytes'
else
    fail 'symlinked registry changes the external JSON bytes'
fi

printf '%s\n' 'Given: stale HOME and agent-root OPSX templates with distinct machine-readable source hashes'
OPSX_PRECEDENCE_HOME="$TMPDIR_ROOT/opsx-precedence-home"
OPSX_PRECEDENCE_AGENT_ROOT="$TMPDIR_ROOT/opsx-precedence-agent-root"
OPSX_PRECEDENCE_REPO="$TMPDIR_ROOT/opsx-precedence-repo"
OPSX_PRECEDENCE_EMPTY_ENV_REPO="$TMPDIR_ROOT/opsx-precedence-empty-env-repo"
OPSX_PACKAGED_APPLY="$COMMAND_TEMPLATE_ROOT/apply.md"
OPSX_STALE_HOME_APPLY="$OPSX_PRECEDENCE_HOME/.claude/commands/opsx/apply.md"
OPSX_AGENT_ROOT_APPLY="$OPSX_PRECEDENCE_AGENT_ROOT/templates/claude/commands/opsx/apply.md"
mkdir -p \
    "$(dirname "$OPSX_STALE_HOME_APPLY")" \
    "$(dirname "$OPSX_AGENT_ROOT_APPLY")" \
    "$OPSX_PRECEDENCE_REPO" \
    "$OPSX_PRECEDENCE_EMPTY_ENV_REPO"
printf '%s\n' '{"fixture_source":"home-stale-v1"}' > "$OPSX_STALE_HOME_APPLY"
printf '%s\n' '{"fixture_source":"agent-root-fallback-v1"}' > "$OPSX_AGENT_ROOT_APPLY"
OPSX_PACKAGED_HASH="$(sha256sum "$OPSX_PACKAGED_APPLY")"
OPSX_PACKAGED_HASH="${OPSX_PACKAGED_HASH%% *}"
OPSX_STALE_HOME_HASH="$(sha256sum "$OPSX_STALE_HOME_APPLY")"
OPSX_STALE_HOME_HASH="${OPSX_STALE_HOME_HASH%% *}"
OPSX_AGENT_ROOT_HASH="$(sha256sum "$OPSX_AGENT_ROOT_APPLY")"
OPSX_AGENT_ROOT_HASH="${OPSX_AGENT_ROOT_HASH%% *}"
if [[ "$OPSX_PACKAGED_HASH" != "$OPSX_STALE_HOME_HASH" \
    && "$OPSX_PACKAGED_HASH" != "$OPSX_AGENT_ROOT_HASH" \
    && "$OPSX_STALE_HOME_HASH" != "$OPSX_AGENT_ROOT_HASH" ]]; then
    pass 'OPSX precedence fixtures have distinct source hashes'
else
    fail 'OPSX precedence fixtures have distinct source hashes'
fi

printf '%s\n' 'When: bootstrap resolves OPSX templates with no explicit override'
if env -u OPSX_COMMAND_TEMPLATE_ROOT \
    HOME="$OPSX_PRECEDENCE_HOME" \
    AGENT_PROTOCOL_ROOT="$OPSX_PRECEDENCE_AGENT_ROOT" \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$OPSX_PRECEDENCE_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-skill-shape-blocks \
        --no-global-agent-pointers \
        --preserve-readmes > "$TMPDIR_ROOT/opsx-precedence.log" 2>&1; then
    pass 'bootstrap resolves a default OPSX command source'
else
    fail 'bootstrap resolves a default OPSX command source'
    cat "$TMPDIR_ROOT/opsx-precedence.log"
fi

printf '%s\n' 'Then: packaged OPSX templates beat stale HOME and agent-root fallbacks'
OPSX_INSTALLED_APPLY="$OPSX_PRECEDENCE_REPO/.claude/commands/opsx/apply.md"
assert_file "$OPSX_INSTALLED_APPLY" 'default OPSX source installs apply.md'
if [[ -f "$OPSX_INSTALLED_APPLY" ]]; then
    OPSX_INSTALLED_HASH="$(sha256sum "$OPSX_INSTALLED_APPLY")"
    OPSX_INSTALLED_HASH="${OPSX_INSTALLED_HASH%% *}"
    assert_equal "$OPSX_INSTALLED_HASH" "$OPSX_PACKAGED_HASH" 'default OPSX source matches the packaged template hash'
fi

printf '%s\n' 'When: OPSX_COMMAND_TEMPLATE_ROOT is present but empty'
if HOME="$OPSX_PRECEDENCE_HOME" \
    AGENT_PROTOCOL_ROOT="$OPSX_PRECEDENCE_AGENT_ROOT" \
    OPSX_COMMAND_TEMPLATE_ROOT='' \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$OPSX_PRECEDENCE_EMPTY_ENV_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-skill-shape-blocks \
        --no-global-agent-pointers \
        --preserve-readmes > "$TMPDIR_ROOT/opsx-empty-env.log" 2>&1; then
    pass 'empty OPSX override is treated as unset'
else
    fail 'empty OPSX override is treated as unset'
    cat "$TMPDIR_ROOT/opsx-empty-env.log"
fi
OPSX_EMPTY_ENV_APPLY="$OPSX_PRECEDENCE_EMPTY_ENV_REPO/.claude/commands/opsx/apply.md"
assert_file "$OPSX_EMPTY_ENV_APPLY" 'empty OPSX override installs default apply.md'
if [[ -f "$OPSX_EMPTY_ENV_APPLY" ]]; then
    OPSX_EMPTY_ENV_HASH="$(sha256sum "$OPSX_EMPTY_ENV_APPLY")"
    OPSX_EMPTY_ENV_HASH="${OPSX_EMPTY_ENV_HASH%% *}"
    assert_equal "$OPSX_EMPTY_ENV_HASH" "$OPSX_PACKAGED_HASH" 'empty OPSX override selects the packaged template hash'
fi

printf '%s\n' 'Given: an explicit OPSX override with a unique machine-readable marker'
OPSX_EXPLICIT_ROOT="$TMPDIR_ROOT/opsx-explicit-root"
OPSX_EXPLICIT_REPO="$TMPDIR_ROOT/opsx-explicit-repo"
OPSX_EXPLICIT_MARKER="$OPSX_EXPLICIT_ROOT/source-id.json"
mkdir -p "$OPSX_EXPLICIT_ROOT" "$OPSX_EXPLICIT_REPO"
printf '%s\n' '{"fixture_source":"explicit-override-v1"}' > "$OPSX_EXPLICIT_MARKER"
OPSX_EXPLICIT_HASH="$(sha256sum "$OPSX_EXPLICIT_MARKER")"
OPSX_EXPLICIT_HASH="${OPSX_EXPLICIT_HASH%% *}"

printf '%s\n' 'When: bootstrap receives the valid non-empty explicit override'
if HOME="$OPSX_PRECEDENCE_HOME" \
    AGENT_PROTOCOL_ROOT="$OPSX_PRECEDENCE_AGENT_ROOT" \
    OPSX_COMMAND_TEMPLATE_ROOT="$OPSX_EXPLICIT_ROOT" \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$OPSX_EXPLICIT_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-global-agent-pointers \
        --preserve-readmes > "$TMPDIR_ROOT/opsx-explicit.log" 2>&1; then
    pass 'valid explicit OPSX override is accepted'
else
    fail 'valid explicit OPSX override is accepted'
    cat "$TMPDIR_ROOT/opsx-explicit.log"
fi

printf '%s\n' 'Then: the explicit marker is installed without packaged fallback content'
OPSX_INSTALLED_EXPLICIT_MARKER="$OPSX_EXPLICIT_REPO/.claude/commands/opsx/source-id.json"
assert_file "$OPSX_INSTALLED_EXPLICIT_MARKER" 'explicit OPSX marker is installed'
if [[ -f "$OPSX_INSTALLED_EXPLICIT_MARKER" ]]; then
    OPSX_INSTALLED_EXPLICIT_HASH="$(sha256sum "$OPSX_INSTALLED_EXPLICIT_MARKER")"
    OPSX_INSTALLED_EXPLICIT_HASH="${OPSX_INSTALLED_EXPLICIT_HASH%% *}"
    assert_equal "$OPSX_INSTALLED_EXPLICIT_HASH" "$OPSX_EXPLICIT_HASH" 'explicit OPSX marker hash is preserved'
fi
assert_not_exists "$OPSX_EXPLICIT_REPO/.claude/commands/opsx/apply.md" 'explicit OPSX override suppresses packaged fallback commands'

printf '%s\n' 'Given: an existing empty and symlink-free explicit OPSX directory'
OPSX_EMPTY_ROOT="$TMPDIR_ROOT/opsx-empty-root"
OPSX_EMPTY_REPO="$TMPDIR_ROOT/opsx-empty-repo"
mkdir -p "$OPSX_EMPTY_ROOT" "$OPSX_EMPTY_REPO"

printf '%s\n' 'When: bootstrap receives the empty safe explicit directory'
if HOME="$OPSX_PRECEDENCE_HOME" \
    AGENT_PROTOCOL_ROOT="$OPSX_PRECEDENCE_AGENT_ROOT" \
    OPSX_COMMAND_TEMPLATE_ROOT="$OPSX_EMPTY_ROOT" \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$OPSX_EMPTY_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-global-agent-pointers \
        --preserve-readmes > "$TMPDIR_ROOT/opsx-empty-root.log" 2>&1; then
    pass 'empty safe explicit OPSX directory is accepted'
else
    fail 'empty safe explicit OPSX directory is accepted'
    cat "$TMPDIR_ROOT/opsx-empty-root.log"
fi
assert_not_exists "$OPSX_EMPTY_REPO/.claude/commands/opsx/apply.md" 'empty explicit OPSX directory suppresses packaged fallback commands'
assert_not_exists "$OPSX_EMPTY_REPO/.claude/commands/opsx/source-id.json" 'empty explicit OPSX directory installs no marker'

printf '%s\n' 'Given: an explicit OPSX source root beneath a symlinked ancestor'
OPSX_ANCESTOR_BASE="$TMPDIR_ROOT/opsx-ancestor-source"
OPSX_ANCESTOR_REAL_ROOT="$OPSX_ANCESTOR_BASE/real"
OPSX_ANCESTOR_LINK="$OPSX_ANCESTOR_BASE/link"
OPSX_ANCESTOR_OVERRIDE="$OPSX_ANCESTOR_LINK/commands"
OPSX_ANCESTOR_REPO="$TMPDIR_ROOT/opsx-ancestor-repo"
OPSX_ANCESTOR_PROTOCOL_ROOT="$TMPDIR_ROOT/opsx-ancestor-protocol"
OPSX_ANCESTOR_REPO_BEFORE="$TMPDIR_ROOT/opsx-ancestor-repo.before"
OPSX_ANCESTOR_REPO_AFTER="$TMPDIR_ROOT/opsx-ancestor-repo.after"
OPSX_ANCESTOR_REPO_MODES_BEFORE="$TMPDIR_ROOT/opsx-ancestor-repo-modes.before"
OPSX_ANCESTOR_REPO_MODES_AFTER="$TMPDIR_ROOT/opsx-ancestor-repo-modes.after"
OPSX_ANCESTOR_PROTOCOL_BEFORE="$TMPDIR_ROOT/opsx-ancestor-protocol.before"
OPSX_ANCESTOR_PROTOCOL_AFTER="$TMPDIR_ROOT/opsx-ancestor-protocol.after"
OPSX_ANCESTOR_PROTOCOL_MODES_BEFORE="$TMPDIR_ROOT/opsx-ancestor-protocol-modes.before"
OPSX_ANCESTOR_PROTOCOL_MODES_AFTER="$TMPDIR_ROOT/opsx-ancestor-protocol-modes.after"
OPSX_ANCESTOR_EXTERNAL_BEFORE="$TMPDIR_ROOT/opsx-ancestor-external.before"
OPSX_ANCESTOR_EXTERNAL_AFTER="$TMPDIR_ROOT/opsx-ancestor-external.after"
OPSX_ANCESTOR_EXTERNAL_MODES_BEFORE="$TMPDIR_ROOT/opsx-ancestor-external-modes.before"
OPSX_ANCESTOR_EXTERNAL_MODES_AFTER="$TMPDIR_ROOT/opsx-ancestor-external-modes.after"
mkdir -p \
    "$OPSX_ANCESTOR_REAL_ROOT/commands" \
    "$OPSX_ANCESTOR_REPO" \
    "$OPSX_ANCESTOR_PROTOCOL_ROOT"
printf '%s\n' 'ancestor source sentinel' > "$OPSX_ANCESTOR_REAL_ROOT/commands/apply.md"
printf '%s\n' 'repository sentinel' > "$OPSX_ANCESTOR_REPO/sentinel.txt"
printf '%s\n' 'protocol sentinel' > "$OPSX_ANCESTOR_PROTOCOL_ROOT/sentinel.txt"
chmod 0700 "$OPSX_ANCESTOR_REAL_ROOT"
chmod 0710 "$OPSX_ANCESTOR_REAL_ROOT/commands"
chmod 0600 "$OPSX_ANCESTOR_REAL_ROOT/commands/apply.md"
chmod 0700 "$OPSX_ANCESTOR_REPO" "$OPSX_ANCESTOR_PROTOCOL_ROOT"
chmod 0600 "$OPSX_ANCESTOR_REPO/sentinel.txt" "$OPSX_ANCESTOR_PROTOCOL_ROOT/sentinel.txt"
ln -s "$OPSX_ANCESTOR_REAL_ROOT" "$OPSX_ANCESTOR_LINK"
git init -q "$OPSX_ANCESTOR_REPO"
snapshot_repo "$OPSX_ANCESTOR_REPO" > "$OPSX_ANCESTOR_REPO_BEFORE"
snapshot_repo_modes "$OPSX_ANCESTOR_REPO" > "$OPSX_ANCESTOR_REPO_MODES_BEFORE"
snapshot_repo "$OPSX_ANCESTOR_PROTOCOL_ROOT" > "$OPSX_ANCESTOR_PROTOCOL_BEFORE"
snapshot_repo_modes "$OPSX_ANCESTOR_PROTOCOL_ROOT" > "$OPSX_ANCESTOR_PROTOCOL_MODES_BEFORE"
snapshot_repo "$OPSX_ANCESTOR_REAL_ROOT" > "$OPSX_ANCESTOR_EXTERNAL_BEFORE"
snapshot_repo_modes "$OPSX_ANCESTOR_REAL_ROOT" > "$OPSX_ANCESTOR_EXTERNAL_MODES_BEFORE"

printf '%s\n' 'When: bootstrap preflights the explicit OPSX source root'
if HOME="$OPSX_PRECEDENCE_HOME" \
    AGENT_PROTOCOL_ROOT="$OPSX_ANCESTOR_PROTOCOL_ROOT" \
    OPSX_COMMAND_TEMPLATE_ROOT="$OPSX_ANCESTOR_OVERRIDE" \
    SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$OPSX_ANCESTOR_REPO" \
        --skip-init \
        --no-speckit-registration \
        --no-worktrees \
        --no-repo-agent-pointers \
        --no-skill-links \
        --no-global-agent-pointers \
        --preserve-readmes > "$TMPDIR_ROOT/opsx-ancestor.log" 2>&1; then
    fail 'bootstrap rejects an explicit OPSX source beneath a symlinked ancestor'
else
    pass 'bootstrap rejects an explicit OPSX source beneath a symlinked ancestor'
fi

printf '%s\n' 'Then: rejection precedes repository, protocol, or external mutation'
snapshot_repo "$OPSX_ANCESTOR_REPO" > "$OPSX_ANCESTOR_REPO_AFTER"
snapshot_repo_modes "$OPSX_ANCESTOR_REPO" > "$OPSX_ANCESTOR_REPO_MODES_AFTER"
snapshot_repo "$OPSX_ANCESTOR_PROTOCOL_ROOT" > "$OPSX_ANCESTOR_PROTOCOL_AFTER"
snapshot_repo_modes "$OPSX_ANCESTOR_PROTOCOL_ROOT" > "$OPSX_ANCESTOR_PROTOCOL_MODES_AFTER"
snapshot_repo "$OPSX_ANCESTOR_REAL_ROOT" > "$OPSX_ANCESTOR_EXTERNAL_AFTER"
snapshot_repo_modes "$OPSX_ANCESTOR_REAL_ROOT" > "$OPSX_ANCESTOR_EXTERNAL_MODES_AFTER"
if cmp -s "$OPSX_ANCESTOR_REPO_BEFORE" "$OPSX_ANCESTOR_REPO_AFTER"; then
    pass 'ancestor-symlink rejection preserves repository bytes and paths'
else
    fail 'ancestor-symlink rejection changes repository bytes or paths'
fi
if cmp -s "$OPSX_ANCESTOR_REPO_MODES_BEFORE" "$OPSX_ANCESTOR_REPO_MODES_AFTER"; then
    pass 'ancestor-symlink rejection preserves repository types and modes'
else
    fail 'ancestor-symlink rejection changes repository types or modes'
fi
if cmp -s "$OPSX_ANCESTOR_PROTOCOL_BEFORE" "$OPSX_ANCESTOR_PROTOCOL_AFTER"; then
    pass 'ancestor-symlink rejection preserves protocol bytes and paths'
else
    fail 'ancestor-symlink rejection changes protocol bytes or paths'
fi
if cmp -s "$OPSX_ANCESTOR_PROTOCOL_MODES_BEFORE" "$OPSX_ANCESTOR_PROTOCOL_MODES_AFTER"; then
    pass 'ancestor-symlink rejection preserves protocol types and modes'
else
    fail 'ancestor-symlink rejection changes protocol types or modes'
fi
if cmp -s "$OPSX_ANCESTOR_EXTERNAL_BEFORE" "$OPSX_ANCESTOR_EXTERNAL_AFTER"; then
    pass 'ancestor-symlink rejection preserves external bytes and paths'
else
    fail 'ancestor-symlink rejection changes external bytes or paths'
fi
if cmp -s "$OPSX_ANCESTOR_EXTERNAL_MODES_BEFORE" "$OPSX_ANCESTOR_EXTERNAL_MODES_AFTER"; then
    pass 'ancestor-symlink rejection preserves external types and modes'
else
    fail 'ancestor-symlink rejection changes external types or modes'
fi
if [[ -L "$OPSX_ANCESTOR_LINK" ]]; then
    pass 'ancestor-symlink rejection preserves the source ancestor symlink'
else
    fail 'ancestor-symlink rejection changes the source ancestor symlink'
fi

printf '%s\n' 'Given: missing, file, root-symlink, and descendant-symlink explicit OPSX overrides'
OPSX_INVALID_HOME="$TMPDIR_ROOT/opsx-invalid-home"
OPSX_INVALID_AGENT_ROOT_BASE="$TMPDIR_ROOT/opsx-invalid-agent-roots"
OPSX_INVALID_ROOT="$TMPDIR_ROOT/opsx-invalid-roots"
OPSX_INVALID_EXTERNAL="$TMPDIR_ROOT/opsx-invalid-external"
mkdir -p \
    "$OPSX_INVALID_HOME/.claude/commands/opsx" \
    "$OPSX_INVALID_AGENT_ROOT_BASE" \
    "$OPSX_INVALID_ROOT/descendant-symlink" \
    "$OPSX_INVALID_EXTERNAL/root-target" \
    "$OPSX_INVALID_EXTERNAL/descendant-target"
printf '%s\n' '{"fixture_source":"invalid-home-fallback-v1"}' > "$OPSX_INVALID_HOME/.claude/commands/opsx/source-id.json"
printf '%s\n' '{"fixture_source":"regular-file-invalid-v1"}' > "$OPSX_INVALID_ROOT/regular-file"
printf '%s\n' '{"fixture_source":"root-target-v1"}' > "$OPSX_INVALID_EXTERNAL/root-target/source-id.json"
printf '%s\n' '{"fixture_source":"descendant-target-v1"}' > "$OPSX_INVALID_EXTERNAL/descendant-target/source-id.json"
printf '%s\n' '{"fixture_source":"descendant-safe-v1"}' > "$OPSX_INVALID_ROOT/descendant-symlink/00-safe.json"
ln -s "$OPSX_INVALID_EXTERNAL/root-target" "$OPSX_INVALID_ROOT/root-symlink"
ln -s "$OPSX_INVALID_EXTERNAL/descendant-target" "$OPSX_INVALID_ROOT/descendant-symlink/99-linked"

for invalid_override_kind in missing regular-file root-symlink descendant-symlink; do
    OPSX_INVALID_REPO="$TMPDIR_ROOT/opsx-invalid-$invalid_override_kind-repo"
    OPSX_INVALID_AGENT_ROOT="$OPSX_INVALID_AGENT_ROOT_BASE/$invalid_override_kind"
    OPSX_INVALID_LOG="$TMPDIR_ROOT/opsx-invalid-$invalid_override_kind.log"
    mkdir -p \
        "$OPSX_INVALID_REPO" \
        "$OPSX_INVALID_AGENT_ROOT/templates/claude/commands/opsx"
    printf '{"fixture_source":"invalid-agent-fallback-%s-v1"}\n' \
        "$invalid_override_kind" \
        > "$OPSX_INVALID_AGENT_ROOT/templates/claude/commands/opsx/source-id.json"
    case "$invalid_override_kind" in
        missing)
            OPSX_INVALID_OVERRIDE="$OPSX_INVALID_ROOT/missing"
            ;;
        regular-file)
            OPSX_INVALID_OVERRIDE="$OPSX_INVALID_ROOT/regular-file"
            ;;
        root-symlink)
            OPSX_INVALID_OVERRIDE="$OPSX_INVALID_ROOT/root-symlink"
            ;;
        descendant-symlink)
            OPSX_INVALID_OVERRIDE="$OPSX_INVALID_ROOT/descendant-symlink"
            ;;
    esac

    printf 'When: bootstrap preflights the %s explicit OPSX override\n' "$invalid_override_kind"
    if HOME="$OPSX_INVALID_HOME" \
        AGENT_PROTOCOL_ROOT="$OPSX_INVALID_AGENT_ROOT" \
        OPSX_COMMAND_TEMPLATE_ROOT="$OPSX_INVALID_OVERRIDE" \
        SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT" \
        python3 "$SETUP_SCRIPT" \
            --repo "$OPSX_INVALID_REPO" \
            --skip-init \
            --no-speckit-registration \
            --no-worktrees \
            --no-repo-agent-pointers \
            --no-skill-links \
            --no-global-agent-pointers \
            --preserve-readmes > "$OPSX_INVALID_LOG" 2>&1; then
        fail "bootstrap rejects the $invalid_override_kind explicit OPSX override"
    else
        pass "bootstrap rejects the $invalid_override_kind explicit OPSX override"
    fi

    printf 'Then: %s override rejection precedes repository or protocol mutation\n' "$invalid_override_kind"
    assert_not_exists "$OPSX_INVALID_REPO/openspec" "$invalid_override_kind OPSX override creates no OpenSpec destination"
    assert_not_exists "$OPSX_INVALID_REPO/.specify" "$invalid_override_kind OPSX override creates no Speckit destination"
    assert_not_exists "$OPSX_INVALID_REPO/.claude" "$invalid_override_kind OPSX override creates no command destination"
    assert_not_exists "$OPSX_INVALID_AGENT_ROOT/AGENTS.md" "$invalid_override_kind OPSX override creates no protocol entrypoint"
    assert_not_exists "$OPSX_INVALID_AGENT_ROOT/protocols" "$invalid_override_kind OPSX override creates no protocol directory"
done

printf '%s\n' 'Given: an OPSX command source tree containing a file symlink'
UNSAFE_COMMAND_ROOT="$TMPDIR_ROOT/unsafe-command-source"
UNSAFE_COMMAND_REPO="$TMPDIR_ROOT/unsafe-command-repo"
UNSAFE_COMMAND_PROTOCOL_ROOT="$TMPDIR_ROOT/unsafe-command-protocol"
UNSAFE_COMMAND_TARGET="$TMPDIR_ROOT/unsafe-command-target.md"
mkdir -p "$UNSAFE_COMMAND_ROOT" "$UNSAFE_COMMAND_REPO"
printf '%s\n' 'safe command copied before the symlink without preflight' > "$UNSAFE_COMMAND_ROOT/00-safe.md"
printf '%s\n' 'outside command target must never be materialized' > "$UNSAFE_COMMAND_TARGET"
ln -s "$UNSAFE_COMMAND_TARGET" "$UNSAFE_COMMAND_ROOT/99-linked.md"
git init -q "$UNSAFE_COMMAND_REPO"

printf '%s\n' 'When: bootstrap encounters the unsafe command source tree'
export OPSX_COMMAND_TEMPLATE_ROOT="$UNSAFE_COMMAND_ROOT"
export AGENT_PROTOCOL_ROOT="$UNSAFE_COMMAND_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$UNSAFE_COMMAND_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-global-agent-pointers \
    --no-skill-links \
    --no-worktrees > "$TMPDIR_ROOT/unsafe-command.log" 2>&1; then
    fail 'bootstrap rejects an OPSX command source tree containing a symlink'
else
    pass 'bootstrap rejects an OPSX command source tree containing a symlink'
fi

printf '%s\n' 'Then: the unsafe command tree is rejected before any of it is copied'
assert_contains "$TMPDIR_ROOT/unsafe-command.log" 'symlink' 'unsafe command rejection identifies the symlink'
assert_not_exists "$UNSAFE_COMMAND_REPO/.claude/commands/opsx/00-safe.md" 'unsafe command preflight leaves no partial safe file'
assert_not_exists "$UNSAFE_COMMAND_REPO/.claude/commands/opsx/99-linked.md" 'unsafe command target is never materialized'

printf '%s\n' 'Given: the configured OPSX command source root is a regular file'
REGULAR_COMMAND_SOURCE="$TMPDIR_ROOT/regular-command-source"
REGULAR_COMMAND_REPO="$TMPDIR_ROOT/regular-command-repo"
REGULAR_COMMAND_PROTOCOL_ROOT="$TMPDIR_ROOT/regular-command-protocol"
printf '%s\n' 'not a source directory' > "$REGULAR_COMMAND_SOURCE"
mkdir -p "$REGULAR_COMMAND_REPO"
git init -q "$REGULAR_COMMAND_REPO"

printf '%s\n' 'When: bootstrap preflights the regular-file source root'
export OPSX_COMMAND_TEMPLATE_ROOT="$REGULAR_COMMAND_SOURCE"
export AGENT_PROTOCOL_ROOT="$REGULAR_COMMAND_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$REGULAR_COMMAND_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-worktrees \
    --no-repo-agent-pointers \
    --no-skill-links \
    --no-global-agent-pointers > "$TMPDIR_ROOT/regular-command.log" 2>&1; then
    fail 'bootstrap rejects a regular-file OPSX command source root'
else
    pass 'bootstrap rejects a regular-file OPSX command source root'
fi

printf '%s\n' 'Then: source rejection occurs before any bootstrap destination is created'
assert_contains "$TMPDIR_ROOT/regular-command.log" 'not a directory' 'regular-file source rejection identifies its type'
assert_not_exists "$REGULAR_COMMAND_REPO/openspec" 'regular-file source rejection leaves no repository destination'
assert_not_exists "$REGULAR_COMMAND_PROTOCOL_ROOT" 'regular-file source rejection leaves no protocol destination'

printf '%s\n' 'Given: a global skill source tree containing a directory symlink'
UNSAFE_SKILL_HOME="$TMPDIR_ROOT/unsafe-skill-home"
UNSAFE_SKILL_REPO="$TMPDIR_ROOT/unsafe-skill-repo"
UNSAFE_SKILL_PROTOCOL_ROOT="$TMPDIR_ROOT/unsafe-skill-protocol"
UNSAFE_SKILL_EXTERNAL_DIR="$TMPDIR_ROOT/unsafe-skill-external"
mkdir -p \
    "$UNSAFE_SKILL_HOME/.agents/skills/ct" \
    "$UNSAFE_SKILL_REPO" \
    "$UNSAFE_SKILL_EXTERNAL_DIR"
printf '%s\n' 'safe skill file copied before the symlink without preflight' > "$UNSAFE_SKILL_HOME/.agents/skills/ct/00-safe.txt"
printf '%s\n' 'outside skill target must never be materialized' > "$UNSAFE_SKILL_EXTERNAL_DIR/secret.txt"
ln -s "$UNSAFE_SKILL_EXTERNAL_DIR" "$UNSAFE_SKILL_HOME/.agents/skills/ct/99-linked-dir"
git init -q "$UNSAFE_SKILL_REPO"

printf '%s\n' 'When: bootstrap encounters the unsafe skill source tree'
export HOME="$UNSAFE_SKILL_HOME"
export AGENT_PROTOCOL_ROOT="$UNSAFE_SKILL_PROTOCOL_ROOT"
export OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$UNSAFE_SKILL_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-global-agent-pointers \
    --no-worktrees > "$TMPDIR_ROOT/unsafe-skill.log" 2>&1; then
    fail 'bootstrap rejects a skill source tree containing a symlink'
else
    pass 'bootstrap rejects a skill source tree containing a symlink'
fi

printf '%s\n' 'Then: the unsafe skill tree is rejected before any of it is copied'
assert_contains "$TMPDIR_ROOT/unsafe-skill.log" 'symlink' 'unsafe skill rejection identifies the symlink'
assert_not_exists "$UNSAFE_SKILL_REPO/.agents/skills/ct/00-safe.txt" 'unsafe skill preflight leaves no partial safe file'
assert_not_exists "$UNSAFE_SKILL_REPO/.agents/skills/ct/99-linked-dir" 'unsafe skill directory target is never materialized'

printf '%s\n' 'Given: isolated copy and wrapper-helper destinations with symlinks, collisions, and restrictive modes'
if python3 - "$SETUP_SCRIPT" "$TMPDIR_ROOT/copy-helper-safety" <<'PY'
from pathlib import Path
import runpy
import stat
import sys

namespace = runpy.run_path(sys.argv[1], run_name="setup_openspeckit_test")
copy_missing_tree = namespace["copy_missing_tree"]
copy_overlay_tree = namespace["copy_overlay_tree"]
ensure_openspec_skill_wrapper = namespace["ensure_openspec_skill_wrapper"]
is_usable_skill_tree = namespace["is_usable_skill_tree"]
link_or_copy_skill = namespace["link_or_copy_skill"]
openspec_skill_wrapper = namespace["openspec_skill_wrapper"]
skill_tree_will_be_usable = namespace["skill_tree_will_be_usable"]
fixture_root = Path(sys.argv[2])
fixture_root.mkdir()
failures = 0


def check(condition, label):
    global failures
    if condition:
        print(f"PASS: {label}")
    else:
        print(f"FAIL: {label}")
        failures += 1


def expect_refusal(action, label):
    global failures
    try:
        action()
    except SystemExit:
        print(f"PASS: {label}")
    except OSError as exc:
        print(f"FAIL: {label}: unexpected {type(exc).__name__}: {exc}")
        failures += 1
    else:
        print(f"FAIL: {label}: unsafe destination was accepted")
        failures += 1


def make_incremental_source(case_root):
    source = case_root / "source"
    (source / "nested").mkdir(parents=True)
    (source / "00-safe.txt").write_text("safe\n", encoding="utf-8")
    (source / "nested" / "payload.txt").write_text("new\n", encoding="utf-8")
    return source


def exercise_incremental_copy(name, copier):
    case_root = fixture_root / name

    retained_root_case = case_root / "retained-root-file-collision"
    source = make_incremental_source(retained_root_case)
    destination = retained_root_case / "destination"
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text("local\n", encoding="utf-8")
    destination.chmod(0o600)
    copier(source, destination, False, False)
    check(destination.is_file(), f"{name}: no-force preserves a root file collision")
    check(destination.read_text(encoding="utf-8") == "local\n", f"{name}: no-force preserves root file content")
    check(stat.S_IMODE(destination.stat().st_mode) == 0o600, f"{name}: no-force preserves root file mode")

    forced_root_case = case_root / "forced-root-file-collision"
    source = make_incremental_source(forced_root_case)
    destination = forced_root_case / "destination"
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text("local\n", encoding="utf-8")
    try:
        copier(source, destination, False, True)
    except OSError as exc:
        check(False, f"{name}: force replaces a root file with the source directory ({type(exc).__name__}: {exc})")
    else:
        check((destination / "nested" / "payload.txt").read_text(encoding="utf-8") == "new\n", f"{name}: force replaces a root file with the source directory")

    retained_directory_case = case_root / "retained-directory-file-collision"
    source = make_incremental_source(retained_directory_case)
    destination = retained_directory_case / "destination"
    destination.mkdir(parents=True)
    retained_directory = destination / "nested"
    retained_directory.write_text("local\n", encoding="utf-8")
    retained_directory.chmod(0o600)
    copier(source, destination, False, False)
    check(retained_directory.is_file(), f"{name}: no-force preserves a nested directory-to-file collision")
    check(retained_directory.read_text(encoding="utf-8") == "local\n", f"{name}: no-force preserves nested file content")
    check(stat.S_IMODE(retained_directory.stat().st_mode) == 0o600, f"{name}: no-force preserves nested file mode")

    forced_directory_case = case_root / "forced-directory-file-collision"
    source = make_incremental_source(forced_directory_case)
    destination = forced_directory_case / "destination"
    destination.mkdir(parents=True)
    (destination / "nested").write_text("local\n", encoding="utf-8")
    try:
        copier(source, destination, False, True)
    except OSError as exc:
        check(False, f"{name}: force replaces a nested file with the source directory ({type(exc).__name__}: {exc})")
    else:
        check((destination / "nested" / "payload.txt").read_text(encoding="utf-8") == "new\n", f"{name}: force replaces a nested file with the source directory")

    valid_case = case_root / "valid-leaf-force"
    source = make_incremental_source(valid_case)
    destination = valid_case / "destination"
    (destination / "nested").mkdir(parents=True)
    external = valid_case / "external.txt"
    external.write_text("old\n", encoding="utf-8")
    external.chmod(0o600)
    (destination / "nested" / "payload.txt").symlink_to(external)
    copier(source, destination, False, True)
    copied_leaf = destination / "nested" / "payload.txt"
    check(copied_leaf.is_file() and not copied_leaf.is_symlink(), f"{name}: force replaces a valid leaf symlink")
    check(external.read_text(encoding="utf-8") == "old\n", f"{name}: valid leaf symlink target content is untouched")
    check(stat.S_IMODE(external.stat().st_mode) == 0o600, f"{name}: valid leaf symlink target mode is untouched")

    broken_case = case_root / "broken-leaf-no-force"
    source = make_incremental_source(broken_case)
    destination = broken_case / "destination"
    (destination / "nested").mkdir(parents=True)
    missing_external = broken_case / "missing-external.txt"
    broken_leaf = destination / "nested" / "payload.txt"
    broken_leaf.symlink_to(missing_external)
    copier(source, destination, False, False)
    check(broken_leaf.is_symlink(), f"{name}: no-force preserves a broken leaf symlink")
    check(not missing_external.exists(), f"{name}: broken leaf symlink target is not created")

    parent_case = case_root / "symlinked-parent"
    source = make_incremental_source(parent_case)
    destination = parent_case / "destination"
    destination.mkdir(parents=True)
    external_directory = parent_case / "external-directory"
    external_directory.mkdir()
    (destination / "nested").symlink_to(external_directory, target_is_directory=True)
    expect_refusal(
        lambda: copier(source, destination, False, False),
        f"{name}: symlinked destination parent fails closed",
    )
    check(not (destination / "00-safe.txt").exists(), f"{name}: destination preflight prevents a partial safe copy")
    check(not (external_directory / "payload.txt").exists(), f"{name}: symlinked parent receives no copied file")

    mode_case = case_root / "retained-modes"
    source = make_incremental_source(mode_case)
    destination = mode_case / "destination"
    (destination / "nested").mkdir(parents=True)
    destination.chmod(0o700)
    (destination / "nested").chmod(0o700)
    copier(source, destination, False, False)
    check(stat.S_IMODE(destination.stat().st_mode) == 0o700, f"{name}: retained root directory stays 0700")
    check(stat.S_IMODE((destination / "nested").stat().st_mode) == 0o700, f"{name}: retained nested directory stays 0700")

    retained_collision_case = case_root / "retained-file-directory-collision"
    source = make_incremental_source(retained_collision_case)
    destination = retained_collision_case / "destination"
    retained_collision = destination / "nested" / "payload.txt"
    retained_collision.mkdir(parents=True)
    retained_collision.chmod(0o700)
    copier(source, destination, False, False)
    check(retained_collision.is_dir(), f"{name}: no-force preserves a leaf directory collision")
    check(stat.S_IMODE(retained_collision.stat().st_mode) == 0o700, f"{name}: no-force preserves a colliding directory mode")
    check(not (retained_collision / "payload.txt").exists(), f"{name}: no-force does not copy inside a colliding directory")

    collision_case = case_root / "forced-file-directory-collision"
    source = make_incremental_source(collision_case)
    destination = collision_case / "destination"
    collision = destination / "nested" / "payload.txt"
    collision.mkdir(parents=True)
    try:
        copier(source, destination, False, True)
    except OSError as exc:
        check(False, f"{name}: force replaces a leaf directory with a regular file ({type(exc).__name__}: {exc})")
    else:
        check(collision.is_file() and not collision.is_symlink(), f"{name}: force replaces a leaf directory with a regular file")
    if collision.is_dir():
        collision.chmod(0o700)


exercise_incremental_copy("copy-missing", copy_missing_tree)
exercise_incremental_copy("copy-overlay", copy_overlay_tree)

overlay_file_root_case = fixture_root / "overlay-file-root"
overlay_source = overlay_file_root_case / "source"
overlay_source.mkdir(parents=True)
(overlay_source / "SKILL.md").write_text("overlay\n", encoding="utf-8")
overlay_destination = overlay_file_root_case / "destination"
overlay_destination.write_text("local\n", encoding="utf-8")
copy_overlay_tree(overlay_source, overlay_destination, False, False)
check(not is_usable_skill_tree(overlay_destination), "copy-overlay: file destination root is not a usable skill tree")
check(not skill_tree_will_be_usable(overlay_destination, False), "copy-overlay: file destination root permits no-force fallback planning")
check(skill_tree_will_be_usable(overlay_destination, True), "copy-overlay: file destination root permits forced replacement planning")

source_symlink_case = fixture_root / "overlay-source-symlink"
source = make_incremental_source(source_symlink_case)
(source / "linked.txt").symlink_to(source_symlink_case / "outside.txt")
overlay_destination = source_symlink_case / "destination"
expect_refusal(
    lambda: copy_overlay_tree(source, overlay_destination, False, True),
    "copy-overlay: source symlink fails closed",
)
check(not overlay_destination.exists(), "copy-overlay: unsafe source leaves no partial destination")

source_file_case = fixture_root / "overlay-source-regular-file"
source_file_case.mkdir()
source = source_file_case / "source"
source.write_text("not a tree\n", encoding="utf-8")
overlay_destination = source_file_case / "destination"
expect_refusal(
    lambda: copy_overlay_tree(source, overlay_destination, False, True),
    "copy-overlay: regular-file source root fails closed",
)
check(not overlay_destination.exists(), "copy-overlay: regular-file source leaves no destination")

skill_source_root = fixture_root / "skill-source"
(skill_source_root / "nested").mkdir(parents=True)
(skill_source_root / "SKILL.md").write_text("fixture skill\n", encoding="utf-8")
(skill_source_root / "nested" / "data.txt").write_text("data\n", encoding="utf-8")

broken_skill_case = fixture_root / "skill-broken-top-level"
broken_skill_destination = broken_skill_case / "destination"
broken_skill_case.mkdir()
broken_skill_destination.symlink_to(broken_skill_case / "missing-skill", target_is_directory=True)
link_or_copy_skill(skill_source_root, broken_skill_destination, False, False)
check(broken_skill_destination.is_dir() and not broken_skill_destination.is_symlink(), "copy-skill: approved broken top-level symlink becomes a regular directory")

skill_parent_case = fixture_root / "skill-symlinked-parent"
skill_parent_case.mkdir()
skill_external_directory = skill_parent_case / "external-directory"
skill_external_directory.mkdir()
skill_parent = skill_parent_case / "linked-parent"
skill_parent.symlink_to(skill_external_directory, target_is_directory=True)
expect_refusal(
    lambda: link_or_copy_skill(skill_source_root, skill_parent / "ct", False, True),
    "copy-skill: symlinked destination parent fails closed",
)
check(not (skill_external_directory / "ct").exists(), "copy-skill: symlinked parent receives no skill tree")

nested_skill_case = fixture_root / "skill-nested-symlink"
nested_skill_destination = nested_skill_case / "destination"
nested_skill_destination.mkdir(parents=True)
skill_external_file = nested_skill_case / "external.txt"
skill_external_file.write_text("old\n", encoding="utf-8")
(nested_skill_destination / "linked.txt").symlink_to(skill_external_file)
expect_refusal(
    lambda: link_or_copy_skill(skill_source_root, nested_skill_destination, False, True),
    "copy-skill: nested destination symlink fails closed under force",
)
check(skill_external_file.read_text(encoding="utf-8") == "old\n", "copy-skill: nested symlink target is untouched")

retained_skill_case = fixture_root / "skill-retained-no-force"
retained_skill_destination = retained_skill_case / "destination"
retained_skill_destination.mkdir(parents=True)
retained_skill_destination.chmod(0o700)
(retained_skill_destination / "local.txt").write_text("local\n", encoding="utf-8")
link_or_copy_skill(skill_source_root, retained_skill_destination, False, False)
check(stat.S_IMODE(retained_skill_destination.stat().st_mode) == 0o700, "copy-skill: retained no-force directory stays 0700")

skill_file_collision_case = fixture_root / "skill-file-collision"
skill_file_collision_case.mkdir()
retained_skill_file = skill_file_collision_case / "retained"
retained_skill_file.write_text("local\n", encoding="utf-8")
retained_skill_file.chmod(0o600)
link_or_copy_skill(skill_source_root, retained_skill_file, False, False)
check(retained_skill_file.read_text(encoding="utf-8") == "local\n", "copy-skill: no-force preserves a file collision")
check(stat.S_IMODE(retained_skill_file.stat().st_mode) == 0o600, "copy-skill: no-force preserves a colliding file mode")
replaced_skill_file = skill_file_collision_case / "replaced"
replaced_skill_file.write_text("local\n", encoding="utf-8")
link_or_copy_skill(skill_source_root, replaced_skill_file, False, True)
check(replaced_skill_file.is_dir() and not replaced_skill_file.is_symlink(), "copy-skill: force replaces a file collision with a skill directory")

wrapper_parent_case = fixture_root / "openspec-wrapper-symlinked-parent"
wrapper_parent_repo = wrapper_parent_case / "repo"
wrapper_parent_external = wrapper_parent_case / "external-skills"
(wrapper_parent_repo / ".agents").mkdir(parents=True)
wrapper_parent_external.mkdir(parents=True)
wrapper_parent_sentinel = wrapper_parent_external / "sentinel.txt"
wrapper_parent_sentinel.write_text("external\n", encoding="utf-8")
(wrapper_parent_repo / ".agents" / "skills").symlink_to(
    wrapper_parent_external,
    target_is_directory=True,
)
wrapper_parent_entries = sorted(
    path.relative_to(wrapper_parent_external).as_posix()
    for path in wrapper_parent_external.rglob("*")
)
expect_refusal(
    lambda: ensure_openspec_skill_wrapper(
        wrapper_parent_repo,
        ".agents",
        "openspec-propose",
        "propose",
        False,
        False,
    ),
    "openspec-wrapper: symlinked parent skill directory is refused",
)
check(
    sorted(
        path.relative_to(wrapper_parent_external).as_posix()
        for path in wrapper_parent_external.rglob("*")
    )
    == wrapper_parent_entries
    and wrapper_parent_sentinel.read_text(encoding="utf-8") == "external\n",
    "openspec-wrapper: symlinked parent leaves the external target untouched",
)

wrapper_file_case = fixture_root / "openspec-wrapper-retained-file"
wrapper_file_repo = wrapper_file_case / "repo"
wrapper_file_destination = wrapper_file_repo / ".agents" / "skills" / "openspec-propose"
wrapper_file_destination.parent.mkdir(parents=True)
wrapper_file_destination.write_text("local wrapper file\n", encoding="utf-8")
ensure_openspec_skill_wrapper(
    wrapper_file_repo,
    ".agents",
    "openspec-propose",
    "propose",
    False,
    False,
)
check(
    wrapper_file_destination.is_file() and not wrapper_file_destination.is_symlink(),
    "openspec-wrapper: no-force preserves an existing regular-file destination",
)
check(
    wrapper_file_destination.is_file()
    and not wrapper_file_destination.is_symlink()
    and wrapper_file_destination.read_text(encoding="utf-8") == "local wrapper file\n",
    "openspec-wrapper: no-force preserves existing regular-file content",
)

wrapper_symlink_case = fixture_root / "openspec-wrapper-retained-symlink"
wrapper_symlink_repo = wrapper_symlink_case / "repo"
wrapper_symlink_destination = wrapper_symlink_repo / ".agents" / "skills" / "openspec-propose"
wrapper_symlink_destination.parent.mkdir(parents=True)
wrapper_symlink_external = wrapper_symlink_case / "external-wrapper.txt"
wrapper_symlink_external.write_text("external wrapper\n", encoding="utf-8")
wrapper_symlink_destination.symlink_to(wrapper_symlink_external)
wrapper_symlink_target = wrapper_symlink_destination.readlink()
ensure_openspec_skill_wrapper(
    wrapper_symlink_repo,
    ".agents",
    "openspec-propose",
    "propose",
    False,
    False,
)
check(
    wrapper_symlink_destination.is_symlink(),
    "openspec-wrapper: no-force preserves an existing symlink destination",
)
check(
    wrapper_symlink_destination.is_symlink()
    and wrapper_symlink_destination.readlink() == wrapper_symlink_target,
    "openspec-wrapper: no-force preserves the existing symlink target",
)
check(
    wrapper_symlink_external.is_file()
    and wrapper_symlink_external.read_text(encoding="utf-8") == "external wrapper\n",
    "openspec-wrapper: no-force leaves the symlink external target untouched",
)

wrapper_skill_symlink_case = fixture_root / "openspec-wrapper-matching-skill-symlink"
wrapper_skill_symlink_repo = wrapper_skill_symlink_case / "repo"
wrapper_skill_symlink_destination = (
    wrapper_skill_symlink_repo / ".agents" / "skills" / "openspec-propose"
)
wrapper_skill_symlink_destination.mkdir(parents=True)
wrapper_skill_symlink_destination.chmod(0o755)
wrapper_skill_symlink_external = wrapper_skill_symlink_case / "external-SKILL.md"
wrapper_skill_symlink_external.write_text(
    openspec_skill_wrapper(
        "openspec-propose",
        "propose",
        "../../../.claude/commands/opsx/propose.md",
    ),
    encoding="utf-8",
)
wrapper_skill_symlink_external.chmod(0o644)
(wrapper_skill_symlink_destination / "SKILL.md").symlink_to(
    wrapper_skill_symlink_external
)
ensure_openspec_skill_wrapper(
    wrapper_skill_symlink_repo,
    ".agents",
    "openspec-propose",
    "propose",
    False,
    True,
)
wrapper_skill_file = wrapper_skill_symlink_destination / "SKILL.md"
check(
    wrapper_skill_file.is_file() and not wrapper_skill_file.is_symlink(),
    "openspec-wrapper: force replaces a matching-content SKILL.md symlink",
)
check(
    wrapper_skill_symlink_external.is_file()
    and wrapper_skill_symlink_external.read_text(encoding="utf-8")
    == openspec_skill_wrapper(
        "openspec-propose",
        "propose",
        "../../../.claude/commands/opsx/propose.md",
    ),
    "openspec-wrapper: matching-content SKILL.md symlink target is untouched",
)

raise SystemExit(1 if failures else 0)
PY
then
    pass 'copy and wrapper helpers reject destination escapes and handle collisions and retained modes'
else
    fail 'copy and wrapper helpers reject destination escapes and handle collisions and retained modes'
fi

printf '%s\n' 'Given: checked destination directories are replaced by symlinks at deterministic publication seams'
if python3 - "$SETUP_SCRIPT" "$TMPDIR_ROOT/pathname-swap-safety" <<'PY'
from contextlib import contextmanager
from pathlib import Path
import os
import runpy
import stat
import sys

namespace = runpy.run_path(sys.argv[1], run_name="setup_openspeckit_test")
copy_missing_tree = namespace["copy_missing_tree"]
ensure_speckit_registration = namespace["ensure_speckit_registration"]
link_or_copy_skill = namespace["link_or_copy_skill"]
write_text = namespace["write_text"]
bootstrap_globals = write_text.__globals__
fixture_root = Path(sys.argv[2])
fixture_root.mkdir()
failures = 0


def check(condition, label):
    global failures
    if condition:
        print(f"PASS: {label}")
    else:
        print(f"FAIL: {label}")
        failures += 1


def tree_bytes(root):
    return {
        path.relative_to(root).as_posix(): path.read_bytes()
        for path in sorted(root.rglob("*"))
        if path.is_file() and not path.is_symlink()
    }


def tree_modes(root):
    paths = [root, *sorted(root.rglob("*"))]
    return {
        "." if path == root else path.relative_to(root).as_posix(): (
            stat.S_IFMT(path.lstat().st_mode),
            stat.S_IMODE(path.lstat().st_mode),
            os.readlink(path) if path.is_symlink() else None,
        )
        for path in paths
    }


def make_external(case_root):
    external = case_root / "external"
    (external / "sentinels").mkdir(parents=True)
    (external / "sentinel.txt").write_bytes(b"external sentinel\x00\xff\n")
    (external / "sentinels" / "nested.txt").write_bytes(b"nested sentinel\n")
    external.chmod(0o700)
    (external / "sentinels").chmod(0o711)
    (external / "sentinel.txt").chmod(0o600)
    (external / "sentinels" / "nested.txt").chmod(0o640)
    return external


def swap_directory(checked_directory, original_directory, external):
    checked_directory.rename(original_directory)
    checked_directory.symlink_to(external, target_is_directory=True)


def run_action(action):
    try:
        action()
    except (OSError, SystemExit):
        return True
    return False


generated_case = fixture_root / "generated-text"
generated_parent = generated_case / "checked-parent"
generated_original = generated_case / "original-parent"
generated_destination = generated_parent / "generated.txt"
generated_external = make_external(generated_case)
generated_parent.mkdir()
generated_bytes_before = tree_bytes(generated_external)
generated_modes_before = tree_modes(generated_external)
generated_swapped = False
original_file_check = bootstrap_globals["ensure_safe_destination_file"]


def swap_after_generated_check(path, safe_directories):
    global generated_swapped
    result = original_file_check(path, safe_directories)
    if path == generated_destination and not generated_swapped:
        swap_directory(generated_parent, generated_original, generated_external)
        generated_swapped = True
    return result


bootstrap_globals["ensure_safe_destination_file"] = swap_after_generated_check
try:
    generated_refused = run_action(
        lambda: write_text(generated_destination, "managed generated text\n", False)
    )
finally:
    bootstrap_globals["ensure_safe_destination_file"] = original_file_check

generated_written_to_original = (
    (generated_original / "generated.txt").is_file()
    and (generated_original / "generated.txt").read_bytes()
    == b"managed generated text\n"
)
check(generated_swapped, "generated text: deterministic swap seam was reached")
check(
    generated_refused or generated_written_to_original,
    "generated text: swap fails closed or writes through the checked original directory",
)
check(
    tree_bytes(generated_external) == generated_bytes_before,
    "generated text: external sentinel tree remains byte-for-byte unchanged",
)
check(
    tree_modes(generated_external) == generated_modes_before,
    "generated text: external sentinel tree remains mode-for-mode unchanged",
)

regular_case = fixture_root / "copied-regular"
regular_source = regular_case / "source"
regular_destination = regular_case / "checked-destination"
regular_original = regular_case / "original-destination"
regular_external = make_external(regular_case)
regular_source.mkdir(parents=True)
regular_destination.mkdir()
(regular_source / "payload.bin").write_bytes(b"copied regular payload\x00\xff\n")
(regular_source / "payload.bin").chmod(0o640)
regular_target = regular_destination / "payload.bin"
regular_bytes_before = tree_bytes(regular_external)
regular_modes_before = tree_modes(regular_external)
regular_swapped = False
original_parent_check = bootstrap_globals["ensure_safe_destination_parent"]


def swap_after_regular_parent_check(path, safe_directories):
    global regular_swapped
    result = original_parent_check(path, safe_directories)
    if path == regular_target and not regular_swapped:
        swap_directory(regular_destination, regular_original, regular_external)
        regular_swapped = True
    return result


bootstrap_globals["ensure_safe_destination_parent"] = swap_after_regular_parent_check
try:
    regular_refused = run_action(
        lambda: copy_missing_tree(regular_source, regular_destination, False, False)
    )
finally:
    bootstrap_globals["ensure_safe_destination_parent"] = original_parent_check

regular_written_to_original = (
    (regular_original / "payload.bin").is_file()
    and (regular_original / "payload.bin").read_bytes()
    == b"copied regular payload\x00\xff\n"
)
check(regular_swapped, "copied regular file: deterministic swap seam was reached")
check(
    regular_refused or regular_written_to_original,
    "copied regular file: swap fails closed or publishes through the checked original directory",
)
check(
    tree_bytes(regular_external) == regular_bytes_before,
    "copied regular file: external sentinel tree remains byte-for-byte unchanged",
)
check(
    tree_modes(regular_external) == regular_modes_before,
    "copied regular file: external sentinel tree remains mode-for-mode unchanged",
)

source_swap_case = fixture_root / "substituted-source-file"
source_swap_root = source_swap_case / "source"
source_swap_destination = source_swap_case / "destination"
source_swap_original = source_swap_case / "preflighted-payload.bin"
source_swap_file = source_swap_root / "payload.bin"
source_swap_root.mkdir(parents=True)
source_swap_file.write_bytes(b"preflighted source payload\x00\xff\n")
source_swap_file.chmod(0o640)
substituted_source_bytes = b"substituted source payload must not copy\x00\xff\n"
source_swapped = False
original_directory_descriptor = bootstrap_globals["directory_descriptor"]


@contextmanager
def swap_source_file_before_open(path, create=False):
    global source_swapped
    if path == source_swap_root and not source_swapped:
        source_swap_file.rename(source_swap_original)
        source_swap_file.write_bytes(substituted_source_bytes)
        source_swap_file.chmod(0o755)
        source_swapped = True
    with original_directory_descriptor(path, create) as descriptor:
        yield descriptor


bootstrap_globals["directory_descriptor"] = swap_source_file_before_open
try:
    source_substitution_refused = run_action(
        lambda: copy_missing_tree(
            source_swap_root,
            source_swap_destination,
            False,
            False,
        )
    )
finally:
    bootstrap_globals["directory_descriptor"] = original_directory_descriptor

source_swap_target = source_swap_destination / "payload.bin"
check(source_swapped, "source regular file: deterministic substitution seam was reached")
check(
    source_substitution_refused,
    "source regular file: substituted object identity fails closed",
)
check(
    not source_swap_target.exists()
    or source_swap_target.read_bytes() != substituted_source_bytes,
    "source regular file: substituted bytes never reach the destination",
)

tree_case = fixture_root / "copied-tree"
tree_source = tree_case / "source-skill"
tree_parent = tree_case / "checked-parent"
tree_original = tree_case / "original-parent"
tree_destination = tree_parent / "copied-skill"
tree_external = make_external(tree_case)
(tree_source / "nested").mkdir(parents=True)
(tree_source / "SKILL.md").write_text("copied tree skill\n", encoding="utf-8")
(tree_source / "nested" / "payload.bin").write_bytes(b"copied tree payload\x00\xff\n")
tree_parent.mkdir()
tree_bytes_before = tree_bytes(tree_external)
tree_modes_before = tree_modes(tree_external)
tree_swapped = False


def swap_after_tree_parent_check(path, safe_directories):
    global tree_swapped
    result = original_parent_check(path, safe_directories)
    if path == tree_destination and not tree_swapped:
        swap_directory(tree_parent, tree_original, tree_external)
        tree_swapped = True
    return result


bootstrap_globals["ensure_safe_destination_parent"] = swap_after_tree_parent_check
try:
    tree_refused = run_action(
        lambda: link_or_copy_skill(tree_source, tree_destination, False, False)
    )
finally:
    bootstrap_globals["ensure_safe_destination_parent"] = original_parent_check

tree_written_to_original = (
    (tree_original / "copied-skill" / "SKILL.md").is_file()
    and (tree_original / "copied-skill" / "SKILL.md").read_text(encoding="utf-8")
    == "copied tree skill\n"
    and (tree_original / "copied-skill" / "nested" / "payload.bin").read_bytes()
    == b"copied tree payload\x00\xff\n"
)
check(tree_swapped, "copied tree: deterministic swap seam was reached")
check(
    tree_refused or tree_written_to_original,
    "copied tree: swap fails closed or publishes through the checked original directory",
)
check(
    tree_bytes(tree_external) == tree_bytes_before,
    "copied tree: external sentinel tree remains byte-for-byte unchanged",
)
check(
    tree_modes(tree_external) == tree_modes_before,
    "copied tree: external sentinel tree remains mode-for-mode unchanged",
)

registration_case = fixture_root / "external-specify"
registration_parent = registration_case / "checked-parent"
registration_original_parent = registration_case / "original-parent"
registration_repo = registration_parent / "repo"
registration_external_parent = registration_case / "external-parent"
registration_external_repo = registration_external_parent / "repo"
(registration_repo / ".specify").mkdir(parents=True)
(registration_external_repo / ".specify" / "sentinels").mkdir(parents=True)
(registration_external_repo / ".specify" / "sentinel.bin").write_bytes(
    b"external specify sentinel\x00\xff\n"
)
(registration_external_repo / ".specify" / "sentinels" / "nested.txt").write_text(
    "nested external specify sentinel\n",
    encoding="utf-8",
)
registration_external_repo.chmod(0o700)
(registration_external_repo / ".specify").chmod(0o711)
(registration_external_repo / ".specify" / "sentinels").chmod(0o750)
(registration_external_repo / ".specify" / "sentinel.bin").chmod(0o600)
(registration_external_repo / ".specify" / "sentinels" / "nested.txt").chmod(0o640)
registration_bytes_before = tree_bytes(registration_external_parent)
registration_modes_before = tree_modes(registration_external_parent)
registration_swapped = False
original_run_command = bootstrap_globals["run_command"]


def staged_specify_with_parent_swap(command, cwd, dry_run):
    global registration_swapped
    if not registration_swapped:
        swap_directory(
            registration_parent,
            registration_original_parent,
            registration_external_parent,
        )
        registration_swapped = True
    if command[1] == "extension":
        destination = cwd / ".specify" / "extensions"
        destination.mkdir(parents=True, exist_ok=True)
        (destination / ".registry").write_text(
            '{"extensions":{"git":{"enabled":true}}}\n',
            encoding="utf-8",
        )
    elif command[1] == "workflow":
        destination = cwd / ".specify" / "workflows"
        destination.mkdir(parents=True, exist_ok=True)
        (destination / "workflow-registry.json").write_text(
            '{"workflows":{"speckit":{}}}\n',
            encoding="utf-8",
        )
    else:
        raise AssertionError(f"unexpected command: {command}")


bootstrap_globals["run_command"] = staged_specify_with_parent_swap
try:
    registration_refused = run_action(
        lambda: ensure_speckit_registration(registration_repo, False, False)
    )
finally:
    bootstrap_globals["run_command"] = original_run_command

registration_original_repo = registration_original_parent / "repo"
registration_imported = (
    (registration_original_repo / ".specify" / "extensions" / ".registry").is_file()
    and (
        registration_original_repo
        / ".specify"
        / "workflows"
        / "workflow-registry.json"
    ).is_file()
)
check(registration_swapped, "external specify: deterministic repository-parent swap seam was reached")
check(
    registration_refused or registration_imported,
    "external specify: swap fails closed or imports through the checked original repository",
)
check(
    tree_bytes(registration_external_parent) == registration_bytes_before,
    "external specify: external sentinel tree remains byte-for-byte unchanged",
)
check(
    tree_modes(registration_external_parent) == registration_modes_before,
    "external specify: external sentinel tree remains mode-for-mode unchanged",
)

raise SystemExit(1 if failures else 0)
PY
then
    pass 'pathname swaps cannot redirect generated text, regular files, or copied trees'
else
    fail 'pathname swaps redirected generated text or copied content outside the checked directory'
fi

printf '%s\n' 'Given: missing, empty, and incomplete worktree skill overlay sources with global fallbacks'
INCOMPLETE_TEMPLATE_ROOT="$TMPDIR_ROOT/incomplete-overlay-templates"
INCOMPLETE_OVERLAY_REPO="$TMPDIR_ROOT/incomplete-overlay-repo"
INCOMPLETE_OVERLAY_PROTOCOL="$TMPDIR_ROOT/incomplete-overlay-protocol"
mkdir -p "$INCOMPLETE_TEMPLATE_ROOT" "$INCOMPLETE_OVERLAY_REPO"
cp -a "$WORKTREE_TEMPLATE_ROOT/." "$INCOMPLETE_TEMPLATE_ROOT/"
rm -rf "$INCOMPLETE_TEMPLATE_ROOT/agents/skills/speckit-specify"
rm -rf "$INCOMPLETE_TEMPLATE_ROOT/claude/skills/speckit-specify"
mkdir -p "$INCOMPLETE_TEMPLATE_ROOT/claude/skills/speckit-specify"
rm -f "$INCOMPLETE_TEMPLATE_ROOT/codex/skills/speckit-specify/SKILL.md"
git init -q "$INCOMPLETE_OVERLAY_REPO"

printf '%s\n' 'When: forced bootstrap runs with the incomplete overlay template root'
export HOME="$FIXTURE_HOME"
export AGENT_PROTOCOL_ROOT="$INCOMPLETE_OVERLAY_PROTOCOL"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$INCOMPLETE_TEMPLATE_ROOT"
export OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" \
    --repo "$INCOMPLETE_OVERLAY_REPO" \
    --skip-init \
    --no-speckit-registration \
    --no-global-agent-pointers \
    --no-skill-shape-blocks \
    --force > "$TMPDIR_ROOT/incomplete-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: incomplete-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/incomplete-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: incomplete overlays defer to global skills while complete overlays remain authoritative'
for skill_mapping in '.agents:agents' '.claude:claude' '.codex:codex'; do
    repo_agent_dir="${skill_mapping%%:*}"
    template_agent_dir="${skill_mapping##*:}"
    fallback_skill="$INCOMPLETE_OVERLAY_REPO/$repo_agent_dir/skills/speckit-specify/SKILL.md"
    assert_contains \
        "$fallback_skill" \
        'GLOBAL SKILL MUST NOT OVERRIDE WORKTREE OVERLAY' \
        "incomplete $template_agent_dir overlay allows global fallback"
    complete_overlay_source="$INCOMPLETE_TEMPLATE_ROOT/$template_agent_dir/skills/speckit-git-feature/SKILL.md"
    complete_overlay_destination="$INCOMPLETE_OVERLAY_REPO/$repo_agent_dir/skills/speckit-git-feature/SKILL.md"
    if cmp -s "$complete_overlay_source" "$complete_overlay_destination"; then
        pass "complete $template_agent_dir overlay remains authoritative under --force"
    else
        fail "complete $template_agent_dir overlay lost authority under --force"
    fi
done

printf '%s\n' 'Given: a hostile umask and pre-existing generated control file with a restrictive mode'
UMASK_HOME="$TMPDIR_ROOT/umask-home"
UMASK_PROTOCOL_ROOT="$TMPDIR_ROOT/umask-agent-protocol"
UMASK_REPO="$TMPDIR_ROOT/umask-repo"
mkdir -p "$UMASK_HOME" "$UMASK_REPO/.specify/templates"
printf '%s\n' '# Existing agent instructions' > "$UMASK_REPO/AGENTS.md"
chmod 0600 "$UMASK_REPO/AGENTS.md"
printf '%s\n' '{"integration":"claude"}' > "$UMASK_REPO/.specify/integration.json"
printf '%s\n' '{"integration":"claude"}' > "$UMASK_REPO/.specify/init-options.json"
printf '%s\n' '# Existing template' > "$UMASK_REPO/.specify/templates/spec-template.md"
git init -q "$UMASK_REPO"

printf '%s\n' 'When: bootstrap creates shared control files and directories under umask 077'
export HOME="$UMASK_HOME"
export AGENT_PROTOCOL_ROOT="$UMASK_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT"
export OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT"
if ! (
    umask 077
    python3 "$SETUP_SCRIPT" \
        --repo "$UMASK_REPO" \
        --no-speckit-registration \
        --no-worktrees \
        --no-skill-links \
        --no-global-agent-pointers > "$TMPDIR_ROOT/umask.log" 2>&1
); then
    printf '%s\n' 'FAIL: hostile-umask bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/umask.log"
    exit 1
fi

printf '%s\n' 'Then: new shared control modes are stable and the existing file mode is preserved'
assert_mode "$UMASK_REPO/AGENTS.md" 600 'hostile umask preserves an existing generated control file mode'
for generated_file in \
    "$UMASK_REPO/CLAUDE.md" \
    "$UMASK_REPO/openspec/config.yaml" \
    "$UMASK_REPO/openspec/README.md" \
    "$UMASK_REPO/openspec/changes/archive/.gitkeep" \
    "$UMASK_REPO/openspec/specs/.gitkeep" \
    "$UMASK_REPO/.specify/README.md" \
    "$UMASK_PROTOCOL_ROOT/AGENTS.md" \
    "$UMASK_PROTOCOL_ROOT/protocols/openspec-speckit-workflow.md" \
    "$UMASK_PROTOCOL_ROOT/protocols/project-agent-bootstrap.md"; do
    assert_mode "$generated_file" 644 "hostile umask creates shared control file as 0644: $generated_file"
done
for generated_directory in \
    "$UMASK_REPO/openspec" \
    "$UMASK_REPO/openspec/changes" \
    "$UMASK_REPO/openspec/changes/archive" \
    "$UMASK_REPO/openspec/specs" \
    "$UMASK_PROTOCOL_ROOT" \
    "$UMASK_PROTOCOL_ROOT/protocols"; do
    assert_mode "$generated_directory" 755 "hostile umask creates shared control directory as 0755: $generated_directory"
done

printf '%s\n' 'Given: a fresh repository and protocol root with sentinel files'
DRY_RUN_HOME="$TMPDIR_ROOT/dry-run-home"
DRY_RUN_PROTOCOL_ROOT="$TMPDIR_ROOT/dry-run-agent-protocol"
DRY_RUN_REPO="$TMPDIR_ROOT/dry-run-repo"
DRY_RUN_REPO_SNAPSHOT_BEFORE="$TMPDIR_ROOT/dry-run-repo.before"
DRY_RUN_REPO_SNAPSHOT_AFTER="$TMPDIR_ROOT/dry-run-repo.after"
DRY_RUN_PROTOCOL_SNAPSHOT_BEFORE="$TMPDIR_ROOT/dry-run-protocol.before"
DRY_RUN_PROTOCOL_SNAPSHOT_AFTER="$TMPDIR_ROOT/dry-run-protocol.after"
DRY_RUN_REPO_MODES_BEFORE="$TMPDIR_ROOT/dry-run-repo-modes.before"
DRY_RUN_REPO_MODES_AFTER="$TMPDIR_ROOT/dry-run-repo-modes.after"
DRY_RUN_PROTOCOL_MODES_BEFORE="$TMPDIR_ROOT/dry-run-protocol-modes.before"
DRY_RUN_PROTOCOL_MODES_AFTER="$TMPDIR_ROOT/dry-run-protocol-modes.after"
mkdir -p "$DRY_RUN_HOME/.agents/skills/ct" "$DRY_RUN_PROTOCOL_ROOT" "$DRY_RUN_REPO"
printf '%s\n' 'dry-run skill fixture' > "$DRY_RUN_HOME/.agents/skills/ct/SKILL.md"
printf '%s\n' 'repo sentinel' > "$DRY_RUN_REPO/.dry-run-sentinel"
printf '%s\n' 'protocol sentinel' > "$DRY_RUN_PROTOCOL_ROOT/.dry-run-sentinel"
mkdir "$DRY_RUN_REPO/.restricted-directory"
chmod 0700 "$DRY_RUN_REPO/.restricted-directory"
ln -s '.dry-run-sentinel' "$DRY_RUN_REPO/.dry-run-symlink"
git init -q "$DRY_RUN_REPO"
snapshot_repo "$DRY_RUN_REPO" > "$DRY_RUN_REPO_SNAPSHOT_BEFORE"
snapshot_repo "$DRY_RUN_PROTOCOL_ROOT" > "$DRY_RUN_PROTOCOL_SNAPSHOT_BEFORE"
snapshot_repo_modes "$DRY_RUN_REPO" > "$DRY_RUN_REPO_MODES_BEFORE"
snapshot_repo_modes "$DRY_RUN_PROTOCOL_ROOT" > "$DRY_RUN_PROTOCOL_MODES_BEFORE"

printf '%s\n' 'When: bootstrap runs with --dry-run against the fresh fixture'
DRY_RUN_FLAGS=(
    --repo "$DRY_RUN_REPO"
    --dry-run
    --skip-init
    --no-speckit-registration
    --no-global-agent-pointers
)
export HOME="$DRY_RUN_HOME"
export AGENT_PROTOCOL_ROOT="$DRY_RUN_PROTOCOL_ROOT"
if ! python3 "$SETUP_SCRIPT" "${DRY_RUN_FLAGS[@]}" > "$TMPDIR_ROOT/dry-run.log" 2>&1; then
    printf '%s\n' 'FAIL: dry-run bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/dry-run.log"
    exit 1
fi

printf '%s\n' 'Then: --dry-run leaves both fresh fixture trees byte-for-byte unchanged'
snapshot_repo "$DRY_RUN_REPO" > "$DRY_RUN_REPO_SNAPSHOT_AFTER"
snapshot_repo "$DRY_RUN_PROTOCOL_ROOT" > "$DRY_RUN_PROTOCOL_SNAPSHOT_AFTER"
snapshot_repo_modes "$DRY_RUN_REPO" > "$DRY_RUN_REPO_MODES_AFTER"
snapshot_repo_modes "$DRY_RUN_PROTOCOL_ROOT" > "$DRY_RUN_PROTOCOL_MODES_AFTER"
if cmp -s "$DRY_RUN_REPO_SNAPSHOT_BEFORE" "$DRY_RUN_REPO_SNAPSHOT_AFTER"; then
    pass '--dry-run preserves fresh repository paths and hashes'
else
    fail '--dry-run changes fresh repository paths or hashes'
fi
if cmp -s "$DRY_RUN_PROTOCOL_SNAPSHOT_BEFORE" "$DRY_RUN_PROTOCOL_SNAPSHOT_AFTER"; then
    pass '--dry-run preserves fresh protocol-root paths and hashes'
else
    fail '--dry-run changes fresh protocol-root paths or hashes'
fi
if cmp -s "$DRY_RUN_REPO_MODES_BEFORE" "$DRY_RUN_REPO_MODES_AFTER"; then
    pass '--dry-run preserves repository path types, symlinks, and modes'
else
    fail '--dry-run changes repository path types, symlinks, or modes'
fi
if cmp -s "$DRY_RUN_PROTOCOL_MODES_BEFORE" "$DRY_RUN_PROTOCOL_MODES_AFTER"; then
    pass '--dry-run preserves protocol-root path types, symlinks, and modes'
else
    fail '--dry-run changes protocol-root path types, symlinks, or modes'
fi

printf '%s\n' 'Given: manifest fixtures covering three-leg, default paths, family holders, and non-manifests'
if python3 - "$SETUP_SCRIPT" "$TMPDIR_ROOT/manifest-parsing" <<'PY'
from pathlib import Path
import runpy
import sys

namespace = runpy.run_path(sys.argv[1], run_name="setup_openspeckit_test")
detect_project_shape = namespace["detect_project_shape"]
is_family_holder = namespace["is_family_holder"]
fixture_root = Path(sys.argv[2])
fixture_root.mkdir()
failures = 0


def check(condition, label):
    global failures
    if condition:
        print(f"PASS: {label}")
    else:
        print(f"FAIL: {label}")
        failures += 1


def make_repo(name, files):
    repo = fixture_root / name
    repo.mkdir()
    for relative_name, content in files.items():
        (repo / relative_name).write_text(content, encoding="utf-8")
    return repo


QUOTED_MANIFEST = """schema_version: 1
kind: project-manifest   # the manifest kind
schema: project-repo-schema
legs:
  - role: assembly
    repository: fixture/Fixture
    path: "."
  - role: spec
    repository: fixture/Fixture-spec
    path: 'spec tree'      # quoted, with a trailing comment
    naming:
      form: project-leg
      role: assembly
  - role: code
    repository: fixture/Fixture-code
    path: "impl"
contracts: []
"""

DEFAULT_PATH_MANIFEST = """kind: project-manifest
schema: project-repo-schema
legs:
  - role: assembly
    path: "."
  - role: spec
  - role: code
"""

TRAILING_LEGS_MANIFEST = """kind: project-manifest
schema: project-repo-schema
legs:
  - role: spec
    path: spec
  - role: code
    path: code
other:
  - role: spec
    path: decoy
"""

quoted = make_repo("quoted", {"project.yaml": QUOTED_MANIFEST})
shape = detect_project_shape(quoted)
check(shape is not None, "manifest: quoted three-leg manifest is detected")
if shape is not None:
    check(shape.spec_path == "spec tree", "manifest: quoted spec path is unquoted")
    check(shape.code_path == "impl", "manifest: quoted code path is unquoted")
    check(shape.spec_leg == quoted / "spec tree", "manifest: spec leg resolves under the root")
    check(shape.code_leg == quoted / "impl", "manifest: code leg resolves under the root")

defaults = make_repo("defaults", {"project.yaml": DEFAULT_PATH_MANIFEST})
shape = detect_project_shape(defaults)
check(shape is not None, "manifest: legs without path: are detected")
if shape is not None:
    check(
        (shape.spec_path, shape.code_path) == ("spec", "code"),
        "manifest: missing leg paths fall back to spec and code",
    )

trailing = make_repo("trailing", {"project.yaml": TRAILING_LEGS_MANIFEST})
shape = detect_project_shape(trailing)
check(
    shape is not None and shape.spec_path == "spec",
    "manifest: a later column-0 key ends the legs list",
)

wrong_kind = make_repo(
    "wrong-kind",
    {"project.yaml": "kind: something-else\nschema: project-repo-schema\nlegs:\n  - role: spec\n"},
)
check(detect_project_shape(wrong_kind) is None, "manifest: a non-project kind is a single repository")

wrong_schema = make_repo(
    "wrong-schema",
    {"project.yaml": "kind: project-manifest\nschema: other\nlegs:\n  - role: spec\n  - role: code\n"},
)
check(detect_project_shape(wrong_schema) is None, "manifest: a foreign schema is a single repository")

missing_code = make_repo(
    "missing-code",
    {"project.yaml": "kind: project-manifest\nschema: project-repo-schema\nlegs:\n  - role: spec\n"},
)
check(detect_project_shape(missing_code) is None, "manifest: a manifest without a code leg is a single repository")

plain = make_repo("plain", {"README.md": "no manifest\n"})
check(detect_project_shape(plain) is None, "manifest: a repository without project.yaml is a single repository")
check(not is_family_holder(plain), "manifest: a repository without family.yaml is not a family holder")

family = make_repo(
    "family",
    {"family.yaml": "schema_version: 1\nkind: family-manifest\nid: fixture-family\n"},
)
check(is_family_holder(family), "manifest: family.yaml with kind family-manifest is a family holder")
check(detect_project_shape(family) is None, "manifest: a family holder has no three-leg shape")

family_with_project = make_repo(
    "family-with-project",
    {
        "family.yaml": "kind: family-manifest\n",
        "project.yaml": "kind: project-manifest\nschema: project-repo-schema\nlegs:\n  - role: spec\n  - role: code\n",
    },
)
check(
    not is_family_holder(family_with_project),
    "manifest: a project.yaml beside family.yaml is not a family holder",
)

escaping = make_repo(
    "escaping",
    {
        "project.yaml": "kind: project-manifest\nschema: project-repo-schema\n"
        "legs:\n  - role: spec\n    path: ../outside\n  - role: code\n    path: code\n"
    },
)
try:
    detect_project_shape(escaping)
except SystemExit:
    print("PASS: manifest: a leg path escaping the root is refused")
else:
    print("FAIL: manifest: a leg path escaping the root is refused")
    failures += 1

raise SystemExit(1 if failures else 0)
PY
then
    pass 'manifest parsing detects three-leg projects, defaults, and family holders'
else
    fail 'manifest parsing detects three-leg projects, defaults, and family holders'
fi

git_fixture() {
    git \
        -c user.name='Bootstrap Test' \
        -c user.email='bootstrap-test@example.invalid' \
        -c protocol.file.allow=always \
        "$@"
}

make_leg_origin() {
    local path="$1"
    local label="$2"
    mkdir -p "$path"
    git init -q -b main "$path"
    printf '%s\n' "$label leg fixture" > "$path/README.md"
    git_fixture -C "$path" add README.md
    git_fixture -C "$path" commit -q -m "initial $label"
}

write_project_manifest() {
    local root="$1"
    cat > "$root/project.yaml" <<'EOF'
schema_version: 1
kind: project-manifest

# The three legs. `assembly` is THIS repository and its path is `.`;
# `spec` and `code` are submodules mounted at the paths below.
id: fixture
name: "Fixture Project"
schema: project-repo-schema
reference: "fixture reference"
elected_by: "fixture"
elected_on: 2026-09-08
topic: xf-project-fixture
visibility: private
tracking_branch: main
neutral_product_pins: []

legs:
  - role: assembly
    repository: fixture/Fixture
    path: "."
    naming:
      form: project-leg
      role: assembly
      also_matches: []
  - role: spec
    repository: fixture/Fixture-spec
    path: spec        # the spec leg mount point
    naming:
      form: project-leg
      role: spec
      also_matches: []
  - role: code
    repository: fixture/Fixture-code
    path: "code"
    naming:
      form: project-leg
      role: code
      also_matches: []

contracts: []
EOF
}

seed_speckit_state() {
    local root="$1"
    mkdir -p "$root/.specify/templates"
    printf '%s\n' '{"integration":"claude"}' > "$root/.specify/integration.json"
    printf '%s\n' '{"integration":"claude"}' > "$root/.specify/init-options.json"
    printf '%s\n' '# Spec template' > "$root/.specify/templates/spec-template.md"
}

make_three_leg_root() {
    local root="$1"
    mkdir -p "$root"
    git init -q -b main "$root"
    git_fixture -C "$root" submodule add -q "$THREE_LEG_SPEC_ORIGIN" spec > /dev/null 2>&1
    git_fixture -C "$root" submodule add -q "$THREE_LEG_CODE_ORIGIN" code > /dev/null 2>&1
    write_project_manifest "$root"
    seed_speckit_state "$root"
}

THREE_LEG_HOME="$TMPDIR_ROOT/three-leg-home"
THREE_LEG_PROTOCOL_ROOT="$TMPDIR_ROOT/three-leg-protocol"
THREE_LEG_SPEC_ORIGIN="$TMPDIR_ROOT/three-leg-origins/spec"
THREE_LEG_CODE_ORIGIN="$TMPDIR_ROOT/three-leg-origins/code"
THREE_LEG_OPSX_TEMPLATES="$TMPDIR_ROOT/three-leg-opsx-templates"
THREE_LEG_ROOT="$TMPDIR_ROOT/three-leg-root"
mkdir -p "$THREE_LEG_HOME" "$THREE_LEG_OPSX_TEMPLATES"
cat > "$THREE_LEG_OPSX_TEMPLATES/apply.md" <<'EOF'
---
name: opsx-apply
---

Fixture OPSX apply command.
EOF
make_leg_origin "$THREE_LEG_SPEC_ORIGIN" spec
make_leg_origin "$THREE_LEG_CODE_ORIGIN" code
make_three_leg_root "$THREE_LEG_ROOT"

if [[ -f "$THREE_LEG_ROOT/spec/README.md" && -e "$THREE_LEG_ROOT/spec/.git" ]]; then
    pass 'Given three-leg fixture mounts a real spec submodule'
else
    fail 'Given three-leg fixture mounts a real spec submodule'
fi
if [[ -f "$THREE_LEG_ROOT/code/README.md" && -e "$THREE_LEG_ROOT/code/.git" ]]; then
    pass 'Given three-leg fixture mounts a real code submodule'
else
    fail 'Given three-leg fixture mounts a real code submodule'
fi

THREE_LEG_FLAGS=(
    --no-speckit-registration
    --no-skill-links
    --no-global-agent-pointers
)

printf '%s\n' 'When: bootstrap runs with --dry-run against the three-leg root'
export HOME="$THREE_LEG_HOME"
export AGENT_PROTOCOL_ROOT="$THREE_LEG_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT"
export OPSX_COMMAND_TEMPLATE_ROOT="$THREE_LEG_OPSX_TEMPLATES"
THREE_LEG_DRY_RUN_LOG="$TMPDIR_ROOT/three-leg-dry-run.log"
THREE_LEG_DRY_BEFORE="$TMPDIR_ROOT/three-leg-dry.before"
THREE_LEG_DRY_AFTER="$TMPDIR_ROOT/three-leg-dry.after"
snapshot_repo "$THREE_LEG_ROOT" > "$THREE_LEG_DRY_BEFORE"
if ! python3 "$SETUP_SCRIPT" --repo "$THREE_LEG_ROOT" --dry-run "${THREE_LEG_FLAGS[@]}" \
    > "$THREE_LEG_DRY_RUN_LOG" 2>&1; then
    printf '%s\n' 'FAIL: three-leg dry-run bootstrap invocation failed:'
    cat "$THREE_LEG_DRY_RUN_LOG"
    exit 1
fi

printf '%s\n' 'Then: the dry run announces the shape, splits its log, and writes nothing'
snapshot_repo "$THREE_LEG_ROOT" > "$THREE_LEG_DRY_AFTER"
assert_contains "$THREE_LEG_DRY_RUN_LOG" 'shape: openRepoShape three-leg' 'three-leg dry run reports the detected shape'
assert_contains "$THREE_LEG_DRY_RUN_LOG" "[spec] would write $THREE_LEG_ROOT/spec/openspec/config.yaml" 'three-leg dry run plans the OpenSpec config in the spec leg'
assert_contains "$THREE_LEG_DRY_RUN_LOG" "[spec] would create directory $THREE_LEG_ROOT/spec/openspec/specs" 'three-leg dry run plans the OpenSpec specs directory in the spec leg'
assert_contains "$THREE_LEG_DRY_RUN_LOG" "[root] would write $THREE_LEG_ROOT/.gitignore" 'three-leg dry run plans the root gitignore'
assert_contains "$THREE_LEG_DRY_RUN_LOG" "[root] would write $THREE_LEG_ROOT/AGENTS.md" 'three-leg dry run plans the root agent pointer'
assert_not_contains "$THREE_LEG_DRY_RUN_LOG" "[spec] would write $THREE_LEG_ROOT/AGENTS.md" 'three-leg dry run keeps root writes out of the spec prefix'
assert_not_contains "$THREE_LEG_DRY_RUN_LOG" "$THREE_LEG_ROOT/code/openspec" 'three-leg dry run plans nothing in the code leg'
if cmp -s "$THREE_LEG_DRY_BEFORE" "$THREE_LEG_DRY_AFTER"; then
    pass 'three-leg dry run leaves the root byte-for-byte unchanged'
else
    fail 'three-leg dry run changes the root'
fi

printf '%s\n' 'When: bootstrap runs for real against the three-leg root'
THREE_LEG_LOG="$TMPDIR_ROOT/three-leg.log"
if ! python3 "$SETUP_SCRIPT" --repo "$THREE_LEG_ROOT" "${THREE_LEG_FLAGS[@]}" \
    > "$THREE_LEG_LOG" 2>&1; then
    printf '%s\n' 'FAIL: three-leg bootstrap invocation failed:'
    cat "$THREE_LEG_LOG"
    exit 1
fi

printf '%s\n' 'Then: OpenSpec scaffolding lands in the spec leg and everything else in the root'
assert_file "$THREE_LEG_ROOT/spec/openspec/config.yaml" 'three-leg OpenSpec config lands in the spec leg'
assert_file "$THREE_LEG_ROOT/spec/openspec/changes/archive/.gitkeep" 'three-leg archive keepfile lands in the spec leg'
assert_file "$THREE_LEG_ROOT/spec/openspec/specs/.gitkeep" 'three-leg specs keepfile lands in the spec leg'
assert_file "$THREE_LEG_ROOT/spec/openspec/README.md" 'three-leg OpenSpec README lands in the spec leg'
assert_contains "$THREE_LEG_ROOT/spec/openspec/README.md" '${AGENT_PROTOCOL_ROOT:-$HOME/.agents}' 'three-leg OpenSpec README keeps the portable protocol root'
assert_not_exists "$THREE_LEG_ROOT/openspec" 'three-leg root receives no OpenSpec directory'
assert_regular_directory "$THREE_LEG_ROOT/.specify" 'three-leg Speckit scaffolding stays in the root'
assert_file "$THREE_LEG_ROOT/.specify/README.md" 'three-leg Speckit README stays in the root'
assert_file "$THREE_LEG_ROOT/AGENTS.md" 'three-leg agent pointer stays in the root'
assert_not_exists "$THREE_LEG_ROOT/spec/AGENTS.md" 'three-leg spec leg receives no agent pointer'
assert_not_exists "$THREE_LEG_ROOT/code/openspec" 'three-leg code leg receives no OpenSpec directory'
assert_not_exists "$THREE_LEG_ROOT/code/.specify" 'three-leg code leg receives no Speckit scaffolding'
assert_not_exists "$THREE_LEG_ROOT/code/AGENTS.md" 'three-leg code leg receives no agent pointer'

printf '%s\n' 'Then: the worktree layout and ignore line describe the three-leg root'
THREE_LEG_GIT_CONFIG="$THREE_LEG_ROOT/.specify/extensions/git/git-config.yml"
assert_contains "$THREE_LEG_GIT_CONFIG" 'worktree_root: worktrees' 'three-leg worktree root defaults to worktrees'
assert_contains "$THREE_LEG_GIT_CONFIG" 'checkout_mode: worktree' 'three-leg checkout mode stays worktree'
assert_contains "$THREE_LEG_ROOT/.gitignore" '/worktrees/' 'three-leg root gitignore carries the worktrees line'
assert_equal "$(grep -Fxc '/worktrees/' "$THREE_LEG_ROOT/.gitignore")" 1 'three-leg root gitignore carries the worktrees line once'

printf '%s\n' 'Then: the managed agent block names the two mount paths'
assert_contains "$THREE_LEG_ROOT/AGENTS.md" '### Repository shape: openRepoShape three-leg' 'three-leg agent block names the shape'
assert_contains "$THREE_LEG_ROOT/AGENTS.md" '- Spec leg: `spec/`' 'three-leg agent block names the spec mount path'
assert_contains "$THREE_LEG_ROOT/AGENTS.md" '- Code leg: `code/`' 'three-leg agent block names the code mount path'
assert_contains "$THREE_LEG_ROOT/AGENTS.md" '`worktrees/<NNN-feature>/spec/`' 'three-leg agent block names the spec worktree path'
assert_contains "$THREE_LEG_ROOT/CLAUDE.md" '### Repository shape: openRepoShape three-leg' 'three-leg shape reaches every agent context file'

printf '%s\n' 'Then: the run closes with the spec-leg paths and the two-commit note'
assert_contains "$THREE_LEG_LOG" 'Two Repositories Means Two Commits' 'three-leg run prints the two-commit note'
assert_contains "$THREE_LEG_LOG" 'Written in the spec repository (spec/):' 'three-leg run lists the spec repository writes'
assert_contains "$THREE_LEG_LOG" "  $THREE_LEG_ROOT/spec/openspec/config.yaml" 'three-leg run names the OpenSpec config as a spec-leg write'
assert_contains "$THREE_LEG_LOG" 'contracts/spec-pin.yaml' 'three-leg run names the pin file to move'

printf '%s\n' 'When: bootstrap reruns against the same three-leg root'
THREE_LEG_FIRST_SNAPSHOT="$TMPDIR_ROOT/three-leg-first.snapshot"
THREE_LEG_SECOND_SNAPSHOT="$TMPDIR_ROOT/three-leg-second.snapshot"
THREE_LEG_FIRST_MODES="$TMPDIR_ROOT/three-leg-first-modes.snapshot"
THREE_LEG_SECOND_MODES="$TMPDIR_ROOT/three-leg-second-modes.snapshot"
snapshot_repo "$THREE_LEG_ROOT" > "$THREE_LEG_FIRST_SNAPSHOT"
snapshot_repo_modes "$THREE_LEG_ROOT" > "$THREE_LEG_FIRST_MODES"
if ! python3 "$SETUP_SCRIPT" --repo "$THREE_LEG_ROOT" "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/three-leg-second.log" 2>&1; then
    printf '%s\n' 'FAIL: second three-leg bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/three-leg-second.log"
    exit 1
fi
snapshot_repo "$THREE_LEG_ROOT" > "$THREE_LEG_SECOND_SNAPSHOT"
snapshot_repo_modes "$THREE_LEG_ROOT" > "$THREE_LEG_SECOND_MODES"

printf '%s\n' 'Then: the second three-leg run changes nothing'
if cmp -s "$THREE_LEG_FIRST_SNAPSHOT" "$THREE_LEG_SECOND_SNAPSHOT"; then
    pass 'second three-leg bootstrap preserves file hashes'
else
    fail 'second three-leg bootstrap changes file hashes'
fi
if cmp -s "$THREE_LEG_FIRST_MODES" "$THREE_LEG_SECOND_MODES"; then
    pass 'second three-leg bootstrap preserves path types and modes'
else
    fail 'second three-leg bootstrap changes path types or modes'
fi
assert_equal "$(grep -Fc '### Repository shape: openRepoShape three-leg' "$THREE_LEG_ROOT/AGENTS.md")" 1 'second three-leg bootstrap keeps one managed shape section'
assert_equal "$(grep -Fxc '/worktrees/' "$THREE_LEG_ROOT/.gitignore")" 1 'second three-leg bootstrap appends no duplicate ignore line'

printf '%s\n' 'Given: a three-leg root whose AGENTS.md opens with the shape pointer'
SHAPE_POINTER_ROOT="$TMPDIR_ROOT/shape-pointer-root"
make_three_leg_root "$SHAPE_POINTER_ROOT"
printf '%s\n' \
    'Read AGENTS-shape.md first — the rules of this repository shape.' \
    '' \
    '# Agent Instructions' \
    '' \
    '## Repository Role' \
    '' \
    'fixture role' > "$SHAPE_POINTER_ROOT/AGENTS.md"

printf '%s\n' 'When: bootstrap writes the managed block into that root'
if ! python3 "$SETUP_SCRIPT" --repo "$SHAPE_POINTER_ROOT" "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/shape-pointer.log" 2>&1; then
    printf '%s\n' 'FAIL: shape-pointer bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/shape-pointer.log"
    exit 1
fi

printf '%s\n' 'Then: line 1 is untouched and the block lands before the first section'
assert_equal \
    "$(sed -n '1p' "$SHAPE_POINTER_ROOT/AGENTS.md")" \
    'Read AGENTS-shape.md first — the rules of this repository shape.' \
    'first-line invariant keeps the shape pointer on line 1'
assert_contains "$SHAPE_POINTER_ROOT/AGENTS.md" '### Repository shape: openRepoShape three-leg' 'shape-pointer root still receives the managed shape section'
assert_contains "$SHAPE_POINTER_ROOT/AGENTS.md" '## Repository Role' 'shape-pointer root keeps its hand-written section'

printf '%s\n' 'Given: a root whose first line is both the shape pointer and the first section heading'
FIRST_LINE_ROOT="$TMPDIR_ROOT/first-line-refusal-root"
make_three_leg_root "$FIRST_LINE_ROOT"
printf '%s\n' \
    '## Read AGENTS-shape.md first' \
    '' \
    'fixture body' > "$FIRST_LINE_ROOT/AGENTS.md"

printf '%s\n' 'When: the managed block would have to displace that line'
if python3 "$SETUP_SCRIPT" --repo "$FIRST_LINE_ROOT" "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/first-line-refusal.log" 2>&1; then
    fail 'bootstrap refuses to move a first line naming AGENTS-shape.md'
else
    pass 'bootstrap refuses to move a first line naming AGENTS-shape.md'
fi

printf '%s\n' 'Then: the refusal names the file and both first lines'
assert_contains "$TMPDIR_ROOT/first-line-refusal.log" "Refusing to move the first line of $FIRST_LINE_ROOT/AGENTS.md" 'first-line refusal names the file'
assert_contains "$TMPDIR_ROOT/first-line-refusal.log" "'## Read AGENTS-shape.md first'" 'first-line refusal quotes the existing first line'
assert_contains "$TMPDIR_ROOT/first-line-refusal.log" "'<!-- OPENSPEC-SPECKIT-GLOBAL:START -->'" 'first-line refusal quotes the proposed first line'
assert_contains "$FIRST_LINE_ROOT/AGENTS.md" '## Read AGENTS-shape.md first' 'first-line refusal leaves the context file unchanged'
assert_not_contains "$FIRST_LINE_ROOT/AGENTS.md" 'OPENSPEC-SPECKIT-GLOBAL' 'first-line refusal writes no managed block'

printf '%s\n' 'Given: a three-leg root whose spec leg was never fetched'
UNFETCHED_ROOT="$TMPDIR_ROOT/unfetched-spec-root"
mkdir -p "$UNFETCHED_ROOT/spec" "$UNFETCHED_ROOT/code"
git init -q -b main "$UNFETCHED_ROOT"
write_project_manifest "$UNFETCHED_ROOT"
seed_speckit_state "$UNFETCHED_ROOT"

printf '%s\n' 'When: bootstrap runs against the unfetched three-leg root'
if python3 "$SETUP_SCRIPT" --repo "$UNFETCHED_ROOT" "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/unfetched-spec.log" 2>&1; then
    fail 'bootstrap refuses a three-leg root whose spec leg is not initialised'
else
    pass 'bootstrap refuses a three-leg root whose spec leg is not initialised'
fi

printf '%s\n' 'Then: the refusal names the remedy and nothing is written'
assert_contains "$TMPDIR_ROOT/unfetched-spec.log" 'is not an initialised git checkout' 'unfetched spec leg refusal names the cause'
assert_contains "$TMPDIR_ROOT/unfetched-spec.log" 'git submodule update --init' 'unfetched spec leg refusal names the submodule command'
assert_contains "$TMPDIR_ROOT/unfetched-spec.log" 'make bootstrap' 'unfetched spec leg refusal names the bootstrap target'
assert_not_exists "$UNFETCHED_ROOT/spec/openspec" 'unfetched spec leg refusal writes nothing in the spec leg'
assert_not_exists "$UNFETCHED_ROOT/openspec" 'unfetched spec leg refusal writes nothing in the root'
assert_not_exists "$UNFETCHED_ROOT/AGENTS.md" 'unfetched spec leg refusal writes no agent pointer'

printf '%s\n' 'Given: a three-leg root whose spec leg directory is missing entirely'
MISSING_LEG_ROOT="$TMPDIR_ROOT/missing-spec-root"
mkdir -p "$MISSING_LEG_ROOT/code"
git init -q -b main "$MISSING_LEG_ROOT"
write_project_manifest "$MISSING_LEG_ROOT"
seed_speckit_state "$MISSING_LEG_ROOT"

printf '%s\n' 'When: bootstrap runs against the root with no spec leg directory'
if python3 "$SETUP_SCRIPT" --repo "$MISSING_LEG_ROOT" "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/missing-spec.log" 2>&1; then
    fail 'bootstrap refuses a three-leg root whose spec leg is missing'
else
    pass 'bootstrap refuses a three-leg root whose spec leg is missing'
fi
assert_contains "$TMPDIR_ROOT/missing-spec.log" 'named by project.yaml is missing' 'missing spec leg refusal names the cause'
assert_contains "$TMPDIR_ROOT/missing-spec.log" 'git submodule update --init' 'missing spec leg refusal names the submodule command'
assert_contains "$TMPDIR_ROOT/missing-spec.log" 'make bootstrap' 'missing spec leg refusal names the bootstrap target'

printf '%s\n' 'Given: a single repository and a family holder'
SHAPE_ON_REPO="$TMPDIR_ROOT/shape-on-repo"
FAMILY_HOLDER_REPO="$TMPDIR_ROOT/family-holder-repo"
mkdir -p "$SHAPE_ON_REPO" "$FAMILY_HOLDER_REPO"
git init -q -b main "$SHAPE_ON_REPO"
git init -q -b main "$FAMILY_HOLDER_REPO"
seed_speckit_state "$SHAPE_ON_REPO"
seed_speckit_state "$FAMILY_HOLDER_REPO"
cat > "$FAMILY_HOLDER_REPO/family.yaml" <<'EOF'
schema_version: 1
kind: family-manifest

# A family holder pins its members' assembly roots and has no legs of its own.
id: fixture-family
name: "Fixture Family"
EOF

printf '%s\n' 'When: --shape on runs against the single repository'
if python3 "$SETUP_SCRIPT" --repo "$SHAPE_ON_REPO" --shape on "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/shape-on.log" 2>&1; then
    fail '--shape on refuses a single repository'
else
    pass '--shape on refuses a single repository'
fi
assert_contains "$TMPDIR_ROOT/shape-on.log" 'Refusing --shape on' '--shape on refusal names the flag'
assert_contains "$TMPDIR_ROOT/shape-on.log" 'no project.yaml with kind: project-manifest' '--shape on refusal names the missing manifest'
assert_not_exists "$SHAPE_ON_REPO/openspec" '--shape on refusal writes nothing'

printf '%s\n' 'When: --shape on runs against the family holder'
if python3 "$SETUP_SCRIPT" --repo "$FAMILY_HOLDER_REPO" --shape on "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/shape-on-family.log" 2>&1; then
    fail '--shape on refuses a family holder'
else
    pass '--shape on refuses a family holder'
fi
assert_contains "$TMPDIR_ROOT/shape-on-family.log" 'family holder' '--shape on refusal names the family holder'

printf '%s\n' 'When: the family holder is bootstrapped with the default shape handling'
if ! python3 "$SETUP_SCRIPT" --repo "$FAMILY_HOLDER_REPO" "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/family-holder.log" 2>&1; then
    printf '%s\n' 'FAIL: family holder bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/family-holder.log"
    exit 1
fi

printf '%s\n' 'Then: the family holder is logged and gets the single-repository layout'
assert_contains "$TMPDIR_ROOT/family-holder.log" 'shape: family holder' 'family holder is logged as such'
assert_file "$FAMILY_HOLDER_REPO/openspec/config.yaml" 'family holder keeps OpenSpec in its own root'
assert_contains "$FAMILY_HOLDER_REPO/.specify/extensions/git/git-config.yml" 'worktree_root: ../family-holder-repo-worktrees' 'family holder uses the single-repository worktree root'
assert_not_exists "$FAMILY_HOLDER_REPO/.gitignore" 'family holder receives no worktrees ignore line'
assert_not_contains "$FAMILY_HOLDER_REPO/AGENTS.md" '### Repository shape: openRepoShape three-leg' 'family holder agent block stays single-repository'

printf '%s\n' 'Given: a three-leg root bootstrapped with --shape off'
SHAPE_OFF_ROOT="$TMPDIR_ROOT/shape-off-root"
make_three_leg_root "$SHAPE_OFF_ROOT"

printf '%s\n' 'When: bootstrap forces the single-repository layout'
if ! python3 "$SETUP_SCRIPT" --repo "$SHAPE_OFF_ROOT" --shape off "${THREE_LEG_FLAGS[@]}" \
    > "$TMPDIR_ROOT/shape-off.log" 2>&1; then
    printf '%s\n' 'FAIL: --shape off bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/shape-off.log"
    exit 1
fi

printf '%s\n' 'Then: everything lands in the root and the legs are untouched'
assert_contains "$TMPDIR_ROOT/shape-off.log" 'shape: single repository (forced by --shape off)' '--shape off reports the forced layout'
assert_file "$SHAPE_OFF_ROOT/openspec/config.yaml" '--shape off keeps OpenSpec in the root'
assert_not_exists "$SHAPE_OFF_ROOT/spec/openspec" '--shape off writes nothing in the spec leg'
assert_contains "$SHAPE_OFF_ROOT/.specify/extensions/git/git-config.yml" 'worktree_root: ../shape-off-root-worktrees' '--shape off uses the single-repository worktree root'
assert_not_exists "$SHAPE_OFF_ROOT/.gitignore" '--shape off adds no worktrees ignore line'
assert_not_contains "$SHAPE_OFF_ROOT/AGENTS.md" '### Repository shape: openRepoShape three-leg' '--shape off agent block stays single-repository'
assert_not_contains "$TMPDIR_ROOT/shape-off.log" '[spec] ' '--shape off prints no spec-leg log prefix'
assert_not_contains "$TMPDIR_ROOT/shape-off.log" 'Two Repositories Means Two Commits' '--shape off prints no two-commit note'

# ---------------------------------------------------------------------------
# The Triad advisory: openxFactory's ratified `prefer-triad-project-shape`,
# task 5.4 (opensoft/workBenches#138). The Triad is the preferred project shape
# and it stays elective and confers nothing. The bootstrap warns in a
# non-interactive run with its exit status and its written bytes unchanged,
# asks once at a terminal with continuing as the default, and is silent in an
# elected Triad, a leg clone, a family holder, a `<user>-wip` repository and a
# repository that records staying single. Every fixture below is a temporary
# repository; no check reads the shape of any repository under review.
# ---------------------------------------------------------------------------
TRIAD_ADVISORY_NEEDLE='is the preferred project shape; it stays elective and confers nothing.'
TRIAD_ADVISORY_WARNING='warning: This is a single repository. The Triad (an assembly root with a spec leg and a code leg)'
TRIAD_ADVISORY_CONVERT="openRepoShape's adopt-project.py converts a repository in place"
TRIAD_ADVISORY_RECORD='a project that stays single can say so in single-repository.yaml. Nothing here changes; work continues.'
TRIAD_QUESTION_NEEDLE='Press Enter to continue (s = show the steps'
TRIAD_LEG_INSTRUCTION='leg of a Triad (its AGENTS.md says so). The shared protocol runs from the Triad'"'"'s assembly root: move there and run setup-openspeckit in it.'

make_single_repo() {
    local root="$1"
    mkdir -p "$root"
    git init -q -b main "$root"
    seed_speckit_state "$root"
}

# Runs the bootstrap with no terminal on either end and records its status.
TRIAD_RUN_STATUS=0
run_triad_bootstrap() {
    local repo="$1"
    local log="$2"
    shift 2
    if python3 "$SETUP_SCRIPT" --repo "$repo" "${THREE_LEG_FLAGS[@]}" "$@" \
        < /dev/null > "$log" 2>&1; then
        TRIAD_RUN_STATUS=0
    else
        TRIAD_RUN_STATUS=$?
    fi
}

snapshot_without_record() {
    snapshot_repo "$1" | grep -v -F './single-repository.yaml' || true
}

snapshot_modes_without_record() {
    snapshot_repo_modes "$1" | grep -v -F './single-repository.yaml' || true
}

write_staying_single_record() {
    cat > "$1/single-repository.yaml" <<'EOF'
# Optional, never owed. Its only reader is the Triad advisory, and it confers
# nothing: no gate, no floor, no grant, no clearance eligibility, no lifecycle
# state and no review difference.
schema_version: 1
kind: single-repository-record
decided_by: "Fixture Person"
decided_on: 2026-10-06
reason: "fixture: this project stays a single repository"
EOF
}

printf '%s\n' 'Given: two identical single repositories, one of which records staying single'
ADVISORY_SINGLE_REPO="$TMPDIR_ROOT/advisory-plain/repo"
ADVISORY_RECORDED_REPO="$TMPDIR_ROOT/advisory-recorded/repo"
make_single_repo "$ADVISORY_SINGLE_REPO"
make_single_repo "$ADVISORY_RECORDED_REPO"
write_staying_single_record "$ADVISORY_RECORDED_REPO"

printf '%s\n' 'When: both are bootstrapped with no terminal'
run_triad_bootstrap "$ADVISORY_SINGLE_REPO" "$TMPDIR_ROOT/advisory-plain.log"
ADVISORY_PLAIN_STATUS="$TRIAD_RUN_STATUS"
run_triad_bootstrap "$ADVISORY_RECORDED_REPO" "$TMPDIR_ROOT/advisory-recorded.log"
ADVISORY_RECORDED_STATUS="$TRIAD_RUN_STATUS"

printf '%s\n' 'Then: the single repository is warned once and the run is otherwise unchanged'
assert_equal "$ADVISORY_PLAIN_STATUS" 0 'Triad advisory: a single repository bootstrapped non-interactively exits 0'
assert_contains "$TMPDIR_ROOT/advisory-plain.log" "$TRIAD_ADVISORY_WARNING" 'Triad advisory: a non-interactive run prints the advisory as a warning'
assert_contains "$TMPDIR_ROOT/advisory-plain.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: the preference is stated with its posture'
assert_contains "$TMPDIR_ROOT/advisory-plain.log" "warning: $TRIAD_ADVISORY_CONVERT" 'Triad advisory: the warning names adopt-project.py as the way to convert'
assert_contains "$TMPDIR_ROOT/advisory-plain.log" "$TRIAD_ADVISORY_RECORD" 'Triad advisory: the warning names single-repository.yaml and says work continues'
assert_equal "$(grep -Fc -- "$TRIAD_ADVISORY_NEEDLE" "$TMPDIR_ROOT/advisory-plain.log")" 1 'Triad advisory: the advisory is given once per run'
assert_not_contains "$TMPDIR_ROOT/advisory-plain.log" "$TRIAD_QUESTION_NEEDLE" 'Triad advisory: a non-interactive run asks nothing'
assert_contains "$TMPDIR_ROOT/advisory-plain.log" 'done' 'Triad advisory: the warned run reaches the end of the bootstrap'
assert_not_exists "$ADVISORY_SINGLE_REPO/single-repository.yaml" 'Triad advisory: nothing writes a staying-single record on the advisory'"'"'s account'
assert_equal "$ADVISORY_RECORDED_STATUS" 0 'Triad advisory: a repository with a valid staying-single record exits 0'
assert_not_contains "$TMPDIR_ROOT/advisory-recorded.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: a valid staying-single record silences the advisory'
assert_not_contains "$TMPDIR_ROOT/advisory-recorded.log" 'single-repository.yaml is present but' 'Triad advisory: a valid staying-single record draws no note'
if cmp -s <(snapshot_without_record "$ADVISORY_SINGLE_REPO") <(snapshot_without_record "$ADVISORY_RECORDED_REPO"); then
    pass 'Triad advisory: a warned run writes exactly the bytes a silent run writes'
else
    fail 'Triad advisory: a warned run writes different bytes from a silent run'
fi
if cmp -s <(snapshot_modes_without_record "$ADVISORY_SINGLE_REPO") <(snapshot_modes_without_record "$ADVISORY_RECORDED_REPO"); then
    pass 'Triad advisory: a warned run leaves the same paths, types and modes as a silent run'
else
    fail 'Triad advisory: a warned run leaves different paths, types or modes from a silent run'
fi
assert_contains "$ADVISORY_RECORDED_REPO/single-repository.yaml" 'kind: single-repository-record' 'Triad advisory: the bootstrap leaves the staying-single record as it was'

printf '%s\n' 'When: the warned repository is bootstrapped again with stdout and stderr apart'
if python3 "$SETUP_SCRIPT" --repo "$ADVISORY_SINGLE_REPO" "${THREE_LEG_FLAGS[@]}" \
    < /dev/null > "$TMPDIR_ROOT/advisory-plain-stdout.log" 2> "$TMPDIR_ROOT/advisory-plain-stderr.log"; then
    pass 'Triad advisory: the rerun exits 0'
else
    fail 'Triad advisory: the rerun exits 0'
fi
assert_contains "$TMPDIR_ROOT/advisory-plain-stderr.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: the warning goes to stderr'
assert_not_contains "$TMPDIR_ROOT/advisory-plain-stdout.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: the warning stays out of the stdout log'
assert_contains "$TMPDIR_ROOT/advisory-plain-stdout.log" 'shape: single repository' 'Triad advisory: the stdout log is unchanged in form'

printf '%s\n' 'Then: the Triad, the family holder and a Triad under --shape off were silent'
for silent_log in \
    "$THREE_LEG_DRY_RUN_LOG" \
    "$THREE_LEG_LOG" \
    "$TMPDIR_ROOT/three-leg-second.log" \
    "$TMPDIR_ROOT/family-holder.log" \
    "$TMPDIR_ROOT/shape-off.log"; do
    assert_not_contains "$silent_log" "$TRIAD_ADVISORY_NEEDLE" "Triad advisory: silent in ${silent_log##*/}"
    assert_not_contains "$silent_log" "$TRIAD_LEG_INSTRUCTION" "Triad advisory: no leg instruction in ${silent_log##*/}"
done

printf '%s\n' 'When: a single repository is bootstrapped with --shape off'
ADVISORY_SHAPE_OFF_REPO="$TMPDIR_ROOT/advisory-shape-off/repo"
make_single_repo "$ADVISORY_SHAPE_OFF_REPO"
run_triad_bootstrap "$ADVISORY_SHAPE_OFF_REPO" "$TMPDIR_ROOT/advisory-shape-off.log" --shape off
assert_equal "$TRIAD_RUN_STATUS" 0 'Triad advisory: --shape off in a single repository exits 0'
assert_contains "$TMPDIR_ROOT/advisory-shape-off.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: --shape off is a layout choice and does not silence the advisory'

printf '%s\n' 'When: a repository whose origin names a <user>-wip repository is bootstrapped'
ADVISORY_WIP_REMOTE_REPO="$TMPDIR_ROOT/advisory-wip-remote/checkout"
make_single_repo "$ADVISORY_WIP_REMOTE_REPO"
git -C "$ADVISORY_WIP_REMOTE_REPO" remote add origin 'git@github.com:fixture-org/alice-wip.git'
run_triad_bootstrap "$ADVISORY_WIP_REMOTE_REPO" "$TMPDIR_ROOT/advisory-wip-remote.log"
assert_equal "$TRIAD_RUN_STATUS" 0 'Triad advisory: a <user>-wip repository exits 0'
assert_not_contains "$TMPDIR_ROOT/advisory-wip-remote.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: silent in a repository whose origin is a <user>-wip repository'

printf '%s\n' 'When: a repository whose origin is not a workspace name, but that workspace.yaml names, is bootstrapped'
ADVISORY_WORKSPACE_HOME="$TMPDIR_ROOT/advisory-workspace-home"
ADVISORY_WORKSPACE_PROTOCOL="$TMPDIR_ROOT/advisory-workspace-protocol"
ADVISORY_WORKSPACE_PATH_REPO="$ADVISORY_WORKSPACE_HOME/personal-index"
ADVISORY_WORKSPACE_SLUG_REPO="$TMPDIR_ROOT/advisory-workspace-slug/checkout"
mkdir -p "$ADVISORY_WORKSPACE_HOME" "$ADVISORY_WORKSPACE_PROTOCOL"
make_single_repo "$ADVISORY_WORKSPACE_PATH_REPO"
make_single_repo "$ADVISORY_WORKSPACE_SLUG_REPO"
git -C "$ADVISORY_WORKSPACE_PATH_REPO" remote add origin 'git@github.com:fixture-org/personal-index.git'
git -C "$ADVISORY_WORKSPACE_SLUG_REPO" remote add origin 'https://github.com/Fixture-Org/Notes-Index.git'
printf '%s\n' \
    '# fixture workspace configuration: repository and path only' \
    'repository: fixture-org/notes-index' \
    'path: ~/personal-index' > "$ADVISORY_WORKSPACE_PROTOCOL/workspace.yaml"
cp "$ADVISORY_WORKSPACE_PROTOCOL/workspace.yaml" "$TMPDIR_ROOT/advisory-workspace.yaml.before"
for workspace_case in path slug; do
    if [[ "$workspace_case" == path ]]; then
        workspace_repo="$ADVISORY_WORKSPACE_PATH_REPO"
    else
        workspace_repo="$ADVISORY_WORKSPACE_SLUG_REPO"
    fi
    if HOME="$ADVISORY_WORKSPACE_HOME" AGENT_PROTOCOL_ROOT="$ADVISORY_WORKSPACE_PROTOCOL" \
        python3 "$SETUP_SCRIPT" --repo "$workspace_repo" "${THREE_LEG_FLAGS[@]}" \
        < /dev/null > "$TMPDIR_ROOT/advisory-workspace-$workspace_case.log" 2>&1; then
        pass "Triad advisory: a workspace.yaml-named repository exits 0 ($workspace_case)"
    else
        fail "Triad advisory: a workspace.yaml-named repository exits 0 ($workspace_case)"
    fi
    assert_not_contains "$TMPDIR_ROOT/advisory-workspace-$workspace_case.log" "$TRIAD_ADVISORY_NEEDLE" "Triad advisory: silent where workspace.yaml names the repository by $workspace_case"
done
if cmp -s "$TMPDIR_ROOT/advisory-workspace.yaml.before" "$ADVISORY_WORKSPACE_PROTOCOL/workspace.yaml"; then
    pass 'Triad advisory: workspace.yaml is read and never written'
else
    fail 'Triad advisory: workspace.yaml was changed'
fi

printf '%s\n' 'When: the same two repositories are bootstrapped without that workspace.yaml'
for workspace_case in path slug; do
    if [[ "$workspace_case" == path ]]; then
        workspace_repo="$ADVISORY_WORKSPACE_PATH_REPO"
    else
        workspace_repo="$ADVISORY_WORKSPACE_SLUG_REPO"
    fi
    run_triad_bootstrap "$workspace_repo" "$TMPDIR_ROOT/advisory-unnamed-$workspace_case.log"
    assert_contains "$TMPDIR_ROOT/advisory-unnamed-$workspace_case.log" "$TRIAD_ADVISORY_NEEDLE" "Triad advisory: no class is guessed from a repository's name or place ($workspace_case)"
done

printf '%s\n' 'When: a leg clone is bootstrapped'
ADVISORY_LEG_REPO="$TMPDIR_ROOT/advisory-leg/Fixture-spec"
make_single_repo "$ADVISORY_LEG_REPO"
printf '%s\n' \
    'This is the **spec leg** of Fixture (`fixture`): requirements, decisions' \
    'and acceptance criteria.' > "$ADVISORY_LEG_REPO/AGENTS.md"
run_triad_bootstrap "$ADVISORY_LEG_REPO" "$TMPDIR_ROOT/advisory-leg.log"
assert_equal "$TRIAD_RUN_STATUS" 0 'Triad advisory: a leg clone exits as before'
assert_not_contains "$TMPDIR_ROOT/advisory-leg.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: silent in a leg clone'
assert_contains "$TMPDIR_ROOT/advisory-leg.log" "warning: This checkout is the spec $TRIAD_LEG_INSTRUCTION" 'Triad advisory: a leg clone is told to move to the assembly root instead'

printf '%s\n' 'Given: staying-single records that are present but cannot silence the advisory'
ADVISORY_RECORD_EXTERNAL="$TMPDIR_ROOT/advisory-record-external.yaml"
write_staying_single_record "$TMPDIR_ROOT"
mv "$TMPDIR_ROOT/single-repository.yaml" "$ADVISORY_RECORD_EXTERNAL"
cp "$ADVISORY_RECORD_EXTERNAL" "$TMPDIR_ROOT/advisory-record-external.before"
for record_case in wrong-kind no-kind directory symlink; do
    record_repo="$TMPDIR_ROOT/advisory-record-$record_case/repo"
    make_single_repo "$record_repo"
    case "$record_case" in
        wrong-kind)
            printf '%s\n' 'schema_version: 1' 'kind: project-manifest' 'decided_by: "Fixture Person"' \
                > "$record_repo/single-repository.yaml"
            record_note="warning: single-repository.yaml carries kind 'project-manifest', not single-repository-record, so it does not silence the Triad advisory."
            ;;
        no-kind)
            printf '%s\n' 'schema_version: 1' 'reason: "no kind at all"' > "$record_repo/single-repository.yaml"
            record_note='warning: single-repository.yaml carries no kind, not single-repository-record, so it does not silence the Triad advisory.'
            ;;
        directory)
            mkdir "$record_repo/single-repository.yaml"
            record_note='warning: single-repository.yaml is present but is not a regular file, so it does not silence the Triad advisory.'
            ;;
        symlink)
            ln -s "$ADVISORY_RECORD_EXTERNAL" "$record_repo/single-repository.yaml"
            record_note='warning: single-repository.yaml is present but is a symlink, which is never followed, so it does not silence the Triad advisory.'
            ;;
    esac
    run_triad_bootstrap "$record_repo" "$TMPDIR_ROOT/advisory-record-$record_case.log"
    assert_equal "$TRIAD_RUN_STATUS" 0 "Triad advisory: an unusable record changes no exit status ($record_case)"
    assert_contains "$TMPDIR_ROOT/advisory-record-$record_case.log" "$record_note" "Triad advisory: an unusable record is reported in one line ($record_case)"
    assert_contains "$TMPDIR_ROOT/advisory-record-$record_case.log" "$TRIAD_ADVISORY_NEEDLE" "Triad advisory: an unusable record does not silence the advisory ($record_case)"
done
if cmp -s "$TMPDIR_ROOT/advisory-record-external.before" "$ADVISORY_RECORD_EXTERNAL"; then
    pass 'Triad advisory: a symlinked record is never followed or changed'
else
    fail 'Triad advisory: a symlinked record target was changed'
fi

printf '%s\n' 'Given: a repository whose AGENTS.md is a symlink to an external leg AGENTS.md'
ADVISORY_LINKED_AGENTS_REPO="$TMPDIR_ROOT/advisory-linked-agents/repo"
ADVISORY_LINKED_AGENTS_EXTERNAL="$TMPDIR_ROOT/advisory-linked-agents-external.md"
make_single_repo "$ADVISORY_LINKED_AGENTS_REPO"
printf '%s\n' 'This is the **code leg** of Elsewhere (`elsewhere`): the implementation' > "$ADVISORY_LINKED_AGENTS_EXTERNAL"
cp "$ADVISORY_LINKED_AGENTS_EXTERNAL" "$TMPDIR_ROOT/advisory-linked-agents-external.before"
ln -s "$ADVISORY_LINKED_AGENTS_EXTERNAL" "$ADVISORY_LINKED_AGENTS_REPO/AGENTS.md"

printf '%s\n' 'When: it is bootstrapped without repository agent pointers, which never touched AGENTS.md'
run_triad_bootstrap "$ADVISORY_LINKED_AGENTS_REPO" "$TMPDIR_ROOT/advisory-linked-agents.log" --no-repo-agent-pointers
assert_equal "$TRIAD_RUN_STATUS" 0 'Triad advisory: a symlinked AGENTS.md never turns the advisory into a refusal'
assert_contains "$TMPDIR_ROOT/advisory-linked-agents.log" "$TRIAD_ADVISORY_NEEDLE" 'Triad advisory: a symlinked AGENTS.md is not followed to find a leg'
assert_not_contains "$TMPDIR_ROOT/advisory-linked-agents.log" "$TRIAD_LEG_INSTRUCTION" 'Triad advisory: a symlinked AGENTS.md is not taken for a leg clone'
if cmp -s "$TMPDIR_ROOT/advisory-linked-agents-external.before" "$ADVISORY_LINKED_AGENTS_EXTERNAL" && [[ -L "$ADVISORY_LINKED_AGENTS_REPO/AGENTS.md" ]]; then
    pass 'Triad advisory: the symlinked AGENTS.md and its target are untouched'
else
    fail 'Triad advisory: the symlinked AGENTS.md or its target changed'
fi

printf '%s\n' 'Given: the advisory'"'"'s helpers, loaded from the script'
if python3 - "$SETUP_SCRIPT" "$TMPDIR_ROOT/triad-advisory-units" <<'PY'
from pathlib import Path
import io
import os
import runpy
import subprocess
import sys

namespace = runpy.run_path(sys.argv[1], run_name="setup_openspeckit_test")
fixture_root = Path(sys.argv[2])
fixture_root.mkdir()
failures = 0


def check(condition, label):
    global failures
    if condition:
        print(f"PASS: Triad advisory unit: {label}")
    else:
        print(f"FAIL: Triad advisory unit: {label}")
        failures += 1


def make_repo(name, files=None, remote=None):
    repo = fixture_root / name
    repo.mkdir(parents=True)
    subprocess.run(["git", "init", "-q", "-b", "main", str(repo)], check=True)
    if remote is not None:
        subprocess.run(["git", "-C", str(repo), "remote", "add", "origin", remote], check=True)
    for relative_name, content in (files or {}).items():
        target = repo / relative_name
        if isinstance(content, bytes):
            target.write_bytes(content)
        else:
            target.write_text(content, encoding="utf-8")
    return repo.resolve()


pattern = namespace["WORKSPACE_REPOSITORY_NAME"]
for name in ("brett-wip", "scott-wip", "a-b-wip", "x1-wip"):
    check(pattern.match(name) is not None, f"{name} is a <user>-wip name")
for name in ("Brett-wip", "brett-wip-old", "wip", "-wip", "brett--wip", "brettwip", "brett-WIP"):
    check(pattern.match(name) is None, f"{name!r} is not a <user>-wip name")

origin_repository = namespace["origin_repository"]
for label, remote, expected in (
    ("scp", "git@github.com:Org/name-wip.git", "Org/name-wip"),
    ("https", "https://github.com/org/x-wip", "org/x-wip"),
    ("ssh with a trailing slash", "ssh://git@github.com/org/x-wip.git/", "org/x-wip"),
    ("local path", "/srv/mirrors/alice-wip.git", "mirrors/alice-wip"),
):
    repo = make_repo(f"origin-{label.replace(' ', '-')}", remote=remote)
    check(origin_repository(repo) == expected, f"origin {label} reads as {expected}")
no_origin = make_repo("origin-none")
check(origin_repository(no_origin) is None, "no origin reads as None")
nested = make_repo("origin-outer", remote="git@github.com:org/outer-wip.git") / "inner"
nested.mkdir()
check(origin_repository(nested) is None, "a directory inside another repository borrows no name")
check(origin_repository(fixture_root / "not-a-repository") is None, "a missing directory reads as None")

TRIAD = "kind: project-manifest\nschema: project-repo-schema\nlegs:\n  - role: assembly\n  - role: spec\n  - role: code\n"
declares_triad = namespace["declares_triad"]
check(declares_triad(make_repo("triad", {"project.yaml": TRIAD})), "a Triad manifest declares the Triad")
check(
    declares_triad(make_repo("triad-escaping", {"project.yaml": TRIAD + "    path: ../outside\n"})),
    "a declared Triad is read without the layout's leg-path validation",
)
check(not declares_triad(make_repo("triad-no-code", {"project.yaml": "kind: project-manifest\nschema: project-repo-schema\nlegs:\n  - role: spec\n"})), "a manifest without a code leg is not a Triad")
check(not declares_triad(make_repo("triad-wrong-kind", {"project.yaml": "kind: other\nschema: project-repo-schema\nlegs:\n  - role: spec\n  - role: code\n"})), "another kind is not a Triad")

declares_family_holder = namespace["declares_family_holder"]
check(declares_family_holder(make_repo("family", {"family.yaml": "kind: family-manifest\n"})), "family.yaml with kind family-manifest is a family holder")
check(not declares_family_holder(make_repo("family-and-project", {"family.yaml": "kind: family-manifest\n", "project.yaml": TRIAD})), "family.yaml beside project.yaml is not a family holder")

leg_clone_role = namespace["leg_clone_role"]
check(leg_clone_role(make_repo("leg-spec", {"AGENTS.md": "This is the **spec leg** of X (`x`): requirements\n"})) == "spec", "the spec leg line names a spec leg")
check(leg_clone_role(make_repo("leg-code", {"AGENTS.md": "# Agent Instructions\n\nThis is the **code leg** of X (`x`): code\n"})) == "code", "the code leg line names a code leg")
check(leg_clone_role(make_repo("leg-with-project", {"AGENTS.md": "This is the **spec leg** of X (`x`)\n", "project.yaml": TRIAD})) is None, "a checkout with project.yaml is never a leg clone")
check(leg_clone_role(make_repo("leg-quoted", {"AGENTS.md": "> This is the **spec leg** of X\n"})) is None, "a quoted mention is not the leg line")
check(leg_clone_role(make_repo("leg-none")) is None, "no AGENTS.md is no leg clone")

record = namespace["single_repository_record"]
VALID = "schema_version: 1\nkind: single-repository-record   # the record kind\ndecided_by: x\ndecided_on: 2026-10-06\nreason: y\n"
check(record(make_repo("record-valid", {"single-repository.yaml": VALID})) == (True, None), "a valid record silences, with no note")
check(record(make_repo("record-quoted", {"single-repository.yaml": 'kind: "single-repository-record"\n'})) == (True, None), "a quoted kind is read as written")
check(record(make_repo("record-absent")) == (False, None), "no record is no note")
silenced, note = record(make_repo("record-wrong", {"single-repository.yaml": "kind: project-manifest\n"}))
check(not silenced and "carries kind 'project-manifest'" in (note or ""), "a wrong kind is reported by name")
silenced, note = record(make_repo("record-nested-kind", {"single-repository.yaml": "record:\n  kind: single-repository-record\n"}))
check(not silenced and "carries no kind" in (note or ""), "only a top-level kind counts")
silenced, note = record(make_repo("record-undecodable", {"single-repository.yaml": b"kind: single-repository-record\n\xff\xfe\n"}))
check(not silenced and "is not UTF-8 text" in (note or ""), "an undecodable record is reported")
silenced, note = record(make_repo("record-non-ascii", {"single-repository.yaml": "kind: sélection\n"}))
check(not silenced and (note or "").isascii(), "a non-ASCII kind is reported in ASCII")

is_interactive_run = namespace["is_interactive_run"]


class Terminal(io.StringIO):
    def isatty(self):
        return True


saved = (sys.stdin, sys.stdout, os.environ.get("CI"))
results = {}
try:
    sys.stdin = Terminal()
    terminal_stdout = Terminal()
    sys.stdout = terminal_stdout
    for value in (None, "", "0", "false", "False", "no", "true", "1", "yes"):
        if value is None:
            os.environ.pop("CI", None)
        else:
            os.environ["CI"] = value
        results[value] = is_interactive_run()
    os.environ.pop("CI", None)
    sys.stdout = io.StringIO()
    results["stdout redirected"] = is_interactive_run()
    sys.stdout = terminal_stdout
    sys.stdin = None
    results["stdin closed"] = is_interactive_run()
finally:
    sys.stdin, sys.stdout = saved[0], saved[1]
    if saved[2] is None:
        os.environ.pop("CI", None)
    else:
        os.environ["CI"] = saved[2]
for value in (None, "", "0", "false", "False", "no"):
    check(results[value] is True, f"terminals with CI={value!r} are interactive")
for value in ("true", "1", "yes"):
    check(results[value] is False, f"CI={value!r} is never interactive")
check(results["stdout redirected"] is False, "a redirected stdout is never interactive")
check(results["stdin closed"] is False, "a closed stdin is never interactive")

emit = namespace["emit_advisory_line"]
ascii_stream = io.TextIOWrapper(io.BytesIO(), encoding="ascii")
try:
    emit(ascii_stream, "path with a non-ASCII é in it")
    emit(None, "no stream at all")
    check(True, "an advisory line never fails on encoding or a missing stream")
except Exception as exc:  # noqa: BLE001 - any escape is the failure under test
    check(False, f"an advisory line never fails on encoding or a missing stream ({exc!r})")

raise SystemExit(1 if failures else 0)
PY
then
    pass 'Triad advisory: helper units pass'
else
    fail 'Triad advisory: helper units pass'
fi

printf '%s\n' 'Given: single repositories bootstrapped on a pseudo-terminal'
if python3 - "$SETUP_SCRIPT" "$TMPDIR_ROOT/triad-advisory-pty" "$ADVISORY_SINGLE_REPO" "${THREE_LEG_FLAGS[@]}" <<'PY'
from pathlib import Path
import os
import select
import signal
import stat
import subprocess
import sys
import time

setup_script = sys.argv[1]
fixture_root = Path(sys.argv[2])
reference_repo = Path(sys.argv[3])
flags = sys.argv[4:]
fixture_root.mkdir()
failures = 0
QUESTION = b"Press Enter to continue"
NEEDLE = "is the preferred project shape; it stays elective and confers nothing."


def check(condition, label):
    global failures
    if condition:
        print(f"PASS: Triad advisory terminal: {label}")
    else:
        print(f"FAIL: Triad advisory terminal: {label}")
        failures += 1


def tree(root):
    entries = {}
    for path in sorted(root.rglob("*")):
        relative = path.relative_to(root)
        if relative.parts[0] == ".git":
            continue
        mode = path.lstat().st_mode
        content = path.read_bytes() if stat.S_ISREG(mode) else None
        entries[relative.as_posix()] = (stat.S_IFMT(mode), stat.S_IMODE(mode), content)
    return entries


def make_repo(name):
    repo = fixture_root / name / "repo"
    (repo / ".specify" / "templates").mkdir(parents=True)
    subprocess.run(["git", "init", "-q", "-b", "main", str(repo)], check=True)
    for state in ("integration.json", "init-options.json"):
        (repo / ".specify" / state).write_text('{"integration":"claude"}\n', encoding="utf-8")
    (repo / ".specify" / "templates" / "spec-template.md").write_text("# Spec template\n", encoding="utf-8")
    return repo


def run_on_terminal(repo, answers, interrupt=False, ci=None, timeout=120):
    """Run the bootstrap with stdin, stdout and stderr on one pseudo-terminal.

    Each answer is written when the next question appears; with ``interrupt``
    the first question is answered by SIGINT instead, sent again each second
    until the process ends, because a signal landing between the prompt and the
    blocking read is absorbed without interrupting that read. Bounded by
    ``timeout``.
    """
    environment = {key: value for key, value in os.environ.items() if key != "CI"}
    if ci is not None:
        environment["CI"] = ci
    master, slave = os.openpty()
    process = subprocess.Popen(
        [sys.executable, setup_script, "--repo", str(repo), *flags],
        stdin=slave,
        stdout=slave,
        stderr=slave,
        env=environment,
        close_fds=True,
        start_new_session=True,
    )
    os.close(slave)
    output = b""
    asked = 0
    pending = list(answers)
    deadline = time.monotonic() + timeout
    timed_out = False
    interrupted_at = None
    try:
        while True:
            if time.monotonic() > deadline:
                timed_out = True
                process.kill()
                break
            if (
                interrupted_at is not None
                and process.poll() is None
                and time.monotonic() - interrupted_at > 1.0
            ):
                process.send_signal(signal.SIGINT)
                interrupted_at = time.monotonic()
            ready, _, _ = select.select([master], [], [], 0.2)
            if not ready:
                if process.poll() is not None:
                    break
                continue
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break
            if not chunk:
                break
            output += chunk
            while asked < output.count(QUESTION):
                asked += 1
                if interrupt:
                    process.send_signal(signal.SIGINT)
                    interrupted_at = time.monotonic()
                elif pending:
                    os.write(master, pending.pop(0))
    finally:
        os.close(master)
    status = process.wait(timeout=30)
    return status, output.decode("utf-8", "replace"), asked, timed_out


reference = tree(reference_repo)
for name, answers, expected_questions in (
    ("enter", [b"\n"], 1),
    ("typed-y", [b"y\n"], 1),
    ("typed-yes", [b"yes\n"], 1),
    ("unrecognised", [b"maybe later\n"], 1),
    ("steps", [b"s\n", b"\n"], 2),
    ("steps-then-anything", [b"SHOW\n", b"maybe\n"], 2),
    ("end-of-file", [b"\x04"], 1),
):
    repo = make_repo(name)
    status, output, asked, timed_out = run_on_terminal(repo, answers)
    check(not timed_out, f"{name}: the run never hangs")
    check(status == 0, f"{name}: the run exits 0 (got {status})")
    check(output.count(NEEDLE) == 1, f"{name}: the advisory is shown once")
    check("warning: This is a single repository." not in output, f"{name}: at a terminal the advisory is said, not warned")
    check(asked == expected_questions, f"{name}: {expected_questions} question(s) asked (got {asked})")
    check("\ndone" in output.replace("\r\n", "\n"), f"{name}: the run continues to the end")
    check(tree(repo) == reference, f"{name}: the run writes exactly what a non-interactive run writes")
    check(not (repo / "single-repository.yaml").exists(), f"{name}: no record is written from the question")
    check("n or Ctrl-C stops before anything is written" in output, f"{name}: the question names n and Ctrl-C as the stop")
    if name.startswith("steps"):
        check("./adopt-project.py plan --source" in output, f"{name}: the steps name adopt-project.py")
        check("kind: single-repository-record, decided_by, decided_on and reason" in output, f"{name}: the steps name the record's fields")
        check("The record is optional, is never owed, and confers nothing." in output, f"{name}: the steps restate the posture")

# Design D2: "Answering no ends the run before it writes anything; that is the
# person choosing to stop, not the advisory refusing". `n` or `no`, in any case
# and with surrounding spaces, at either question, takes Ctrl-C's path.
for name, answers, expected_questions in (
    ("typed-n", [b"n\n"], 1),
    ("typed-no", [b"no\n"], 1),
    ("typed-NO", [b"NO\n"], 1),
    ("typed-spaced-No", [b" No \n"], 1),
    ("steps-then-n", [b"s\n", b"n\n"], 2),
    ("steps-then-no", [b"steps\n", b"No\n"], 2),
):
    repo = make_repo(name)
    before = tree(repo)
    status, output, asked, timed_out = run_on_terminal(repo, answers)
    check(not timed_out, f"{name}: the run never hangs")
    check(status == -signal.SIGINT, f"{name}: the run ends as an interrupt ends, by SIGINT (got {status})")
    check(asked == expected_questions, f"{name}: {expected_questions} question(s) asked (got {asked})")
    check(output.count(NEEDLE) == 1, f"{name}: the advisory is shown once")
    check("Stopped at your request; nothing was written." in output, f"{name}: the stop is said")
    check("\ndone" not in output.replace("\r\n", "\n"), f"{name}: the run stops before the bootstrap runs")
    check(tree(repo) == before, f"{name}: nothing was written")
    check(not (repo / "single-repository.yaml").exists(), f"{name}: no record is written from the question")

repo = make_repo("interrupt")
before = tree(repo)
status, output, asked, timed_out = run_on_terminal(repo, [], interrupt=True)
check(not timed_out, "interrupt: the run never hangs")
check(status == -signal.SIGINT, f"interrupt: the run ends as an interrupt ends, by SIGINT (got {status})")
check("Stopped at your request; nothing was written." in output, "interrupt: the stop is said")
check(tree(repo) == before, "interrupt: nothing was written")

repo = make_repo("ci")
status, output, asked, timed_out = run_on_terminal(repo, [], ci="true")
check(not timed_out, "CI: the run never hangs")
check(status == 0, f"CI: the run exits 0 (got {status})")
check(asked == 0, "CI: nothing is asked on a terminal under CI")
check("warning: This is a single repository." in output, "CI: the advisory is a warning")
check(tree(repo) == reference, "CI: the run writes exactly what a non-interactive run writes")

raise SystemExit(1 if failures else 0)
PY
then
    pass 'Triad advisory: the terminal question continues by default, stops on n, and converts nothing'
else
    fail 'Triad advisory: the terminal question continues by default, stops on n, and converts nothing'
fi

printf '%s\n' 'Given: skills and commands that should carry the managed shape block'
SHAPE_BLOCK_ROOT="$TMPDIR_ROOT/shape-block-root"
SHAPE_BLOCK_HOME="$TMPDIR_ROOT/shape-block-home"
SHAPE_BLOCK_PROTOCOL_ROOT="$TMPDIR_ROOT/shape-block-protocol"
SHAPE_BLOCK_EXTERNAL="$TMPDIR_ROOT/shape-block-external"
make_three_leg_root "$SHAPE_BLOCK_ROOT"
printf '%s\n' '# repository-specific ignores' '*.log' > "$SHAPE_BLOCK_ROOT/.gitignore"
mkdir -p \
    "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan" \
    "$SHAPE_BLOCK_ROOT/.claude/skills/ct" \
    "$SHAPE_BLOCK_ROOT/.claude/skills/openspec-propose" \
    "$SHAPE_BLOCK_ROOT/.agents/skills/speckit-tasks" \
    "$SHAPE_BLOCK_ROOT/.codex/skills/speckit-tasks" \
    "$SHAPE_BLOCK_HOME/.claude/skills/speckit-plan" \
    "$SHAPE_BLOCK_HOME/.claude/skills/ctp" \
    "$SHAPE_BLOCK_HOME/.agents/skills/speckit-tasks" \
    "$SHAPE_BLOCK_HOME/.codex/skills/openspec-apply-change" \
    "$SHAPE_BLOCK_HOME/.codex/skills/speckit-linked" \
    "$SHAPE_BLOCK_EXTERNAL"
cat > "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" <<'EOF'
---
name: speckit-plan
description: fixture plan skill
---

Run the planning workflow from the repo root.
EOF
printf '%s\n' 'fixture ct skill without frontmatter' > "$SHAPE_BLOCK_ROOT/.claude/skills/ct/SKILL.md"
printf '%s\n' 'fixture repo-local OpenSpec wrapper' > "$SHAPE_BLOCK_ROOT/.claude/skills/openspec-propose/SKILL.md"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_ROOT/.agents/skills/speckit-tasks/SKILL.md"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_ROOT/.codex/skills/speckit-tasks/SKILL.md"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_HOME/.claude/skills/speckit-plan/SKILL.md"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_HOME/.claude/skills/ctp/SKILL.md"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_HOME/.agents/skills/speckit-tasks/SKILL.md"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_HOME/.codex/skills/openspec-apply-change/SKILL.md"
printf '%s\n' 'external skill body' > "$SHAPE_BLOCK_EXTERNAL/SKILL.md"
ln -s "$SHAPE_BLOCK_EXTERNAL/SKILL.md" "$SHAPE_BLOCK_HOME/.codex/skills/speckit-linked/SKILL.md"

printf '%s\n' 'When: bootstrap maintains the managed shape block'
export HOME="$SHAPE_BLOCK_HOME"
export AGENT_PROTOCOL_ROOT="$SHAPE_BLOCK_PROTOCOL_ROOT"
if ! python3 "$SETUP_SCRIPT" \
    --repo "$SHAPE_BLOCK_ROOT" \
    --no-speckit-registration \
    --no-skill-links \
    --preserve-readmes > "$TMPDIR_ROOT/shape-block.log" 2>&1; then
    printf '%s\n' 'FAIL: shape-block bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/shape-block.log"
    exit 1
fi

printf '%s\n' 'Then: an existing root gitignore keeps its content and gains the worktrees line'
assert_contains "$SHAPE_BLOCK_ROOT/.gitignore" '# repository-specific ignores' 'existing gitignore comment survives the worktrees line'
assert_contains "$SHAPE_BLOCK_ROOT/.gitignore" '*.log' 'existing gitignore entry survives the worktrees line'
assert_equal "$(grep -Fxc '/worktrees/' "$SHAPE_BLOCK_ROOT/.gitignore")" 1 'existing gitignore gains exactly one worktrees line'

printf '%s\n' 'Then: repo-local targets carry a relocatable block directly after the frontmatter'
SHAPE_BLOCK_PLAN="$SHAPE_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md"
assert_equal "$(sed -n '4p' "$SHAPE_BLOCK_PLAN")" '---' 'managed shape block leaves the frontmatter intact'
assert_equal "$(sed -n '5p' "$SHAPE_BLOCK_PLAN")" '' 'managed shape block leaves a blank line after the frontmatter'
assert_equal "$(sed -n '6p' "$SHAPE_BLOCK_PLAN")" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'managed shape block opens directly after the frontmatter'
assert_contains "$SHAPE_BLOCK_PLAN" '## Repository Shape (managed by setup-openspeckit)' 'managed shape block carries its heading'
assert_contains "$SHAPE_BLOCK_PLAN" '${AGENT_PROTOCOL_ROOT:-$HOME/.agents}/protocols/openspec-speckit-workflow.md' 'repo-local shape block uses the portable protocol root'
assert_not_contains "$SHAPE_BLOCK_PLAN" "$SHAPE_BLOCK_PROTOCOL_ROOT" 'repo-local shape block omits the absolute protocol root'
assert_contains "$SHAPE_BLOCK_PLAN" 'Run the planning workflow from the repo root.' 'managed shape block preserves the skill body'
assert_contains "$SHAPE_BLOCK_ROOT/.agents/skills/speckit-tasks/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'managed shape block reaches Agents skills'
assert_contains "$SHAPE_BLOCK_ROOT/.codex/skills/speckit-tasks/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'managed shape block reaches Codex skills'
assert_contains "$SHAPE_BLOCK_ROOT/.claude/skills/speckit-specify/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'managed shape block reaches the installed worktree overlay skills'
assert_contains "$SHAPE_BLOCK_ROOT/.claude/commands/opsx/apply.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'managed shape block reaches the OPSX commands'
assert_equal "$(sed -n '1p' "$SHAPE_BLOCK_ROOT/.claude/skills/ct/SKILL.md")" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'managed shape block opens a file without frontmatter'
assert_not_contains "$SHAPE_BLOCK_ROOT/.claude/skills/openspec-propose/SKILL.md" 'OPENSPEC-SPECKIT-SHAPE' 'managed shape block skips repo-local OpenSpec wrappers'

printf '%s\n' 'Then: user-global targets carry the protocol root as configured and symlinks are skipped'
assert_contains "$SHAPE_BLOCK_HOME/.claude/skills/speckit-plan/SKILL.md" "$SHAPE_BLOCK_PROTOCOL_ROOT/protocols/openspec-speckit-workflow.md" 'user-global shape block uses the protocol root as configured'
assert_contains "$SHAPE_BLOCK_HOME/.claude/skills/ctp/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'user-global shape block reaches ctp'
assert_contains "$SHAPE_BLOCK_HOME/.agents/skills/speckit-tasks/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'user-global shape block reaches Agents skills'
assert_contains "$SHAPE_BLOCK_HOME/.codex/skills/openspec-apply-change/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'user-global shape block reaches Codex OpenSpec skills'
assert_not_contains "$SHAPE_BLOCK_EXTERNAL/SKILL.md" 'OPENSPEC-SPECKIT-SHAPE' 'managed shape block never follows a symlinked SKILL.md'
if [[ -L "$SHAPE_BLOCK_HOME/.codex/skills/speckit-linked/SKILL.md" ]]; then
    pass 'managed shape block leaves a symlinked SKILL.md as a symlink'
else
    fail 'managed shape block leaves a symlinked SKILL.md as a symlink'
fi

printf '%s\n' 'When: bootstrap reruns and then reruns with --no-skill-shape-blocks'
SHAPE_BLOCK_FIRST="$TMPDIR_ROOT/shape-block-first.snapshot"
SHAPE_BLOCK_SECOND="$TMPDIR_ROOT/shape-block-second.snapshot"
snapshot_repo "$SHAPE_BLOCK_ROOT" > "$SHAPE_BLOCK_FIRST"
if ! python3 "$SETUP_SCRIPT" \
    --repo "$SHAPE_BLOCK_ROOT" \
    --no-speckit-registration \
    --no-skill-links \
    --preserve-readmes > "$TMPDIR_ROOT/shape-block-second.log" 2>&1; then
    printf '%s\n' 'FAIL: second shape-block bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/shape-block-second.log"
    exit 1
fi
snapshot_repo "$SHAPE_BLOCK_ROOT" > "$SHAPE_BLOCK_SECOND"
if cmp -s "$SHAPE_BLOCK_FIRST" "$SHAPE_BLOCK_SECOND"; then
    pass 'managed shape block is idempotent'
else
    fail 'managed shape block changes on rerun'
fi
assert_equal "$(grep -Fc '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' "$SHAPE_BLOCK_PLAN")" 1 'managed shape block keeps one start marker'
assert_equal "$(grep -Fc '<!-- OPENSPEC-SPECKIT-SHAPE:END -->' "$SHAPE_BLOCK_PLAN")" 1 'managed shape block keeps one end marker'

SKIPPED_BLOCK_ROOT="$TMPDIR_ROOT/skipped-block-root"
make_three_leg_root "$SKIPPED_BLOCK_ROOT"
mkdir -p "$SKIPPED_BLOCK_ROOT/.claude/skills/speckit-plan"
cp "$SHAPE_BLOCK_ROOT/.claude/skills/ct/SKILL.md" "$TMPDIR_ROOT/shape-block-ct-reference"
cat > "$SKIPPED_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" <<'EOF'
---
name: speckit-plan
---

fixture body
EOF
if ! python3 "$SETUP_SCRIPT" \
    --repo "$SKIPPED_BLOCK_ROOT" \
    --no-speckit-registration \
    --no-skill-links \
    --no-skill-shape-blocks \
    --no-global-agent-pointers \
    --preserve-readmes > "$TMPDIR_ROOT/skipped-block.log" 2>&1; then
    printf '%s\n' 'FAIL: --no-skill-shape-blocks bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/skipped-block.log"
    exit 1
fi
assert_not_contains "$SKIPPED_BLOCK_ROOT/.claude/skills/speckit-plan/SKILL.md" 'OPENSPEC-SPECKIT-SHAPE' '--no-skill-shape-blocks leaves skills alone'

printf '%s\n' 'Given: Speckit build skills, model-routing templates, and a user-global skills root reached through a symlink'
ROUTING_ROOT="$TMPDIR_ROOT/routing-root"
ROUTING_HOME="$TMPDIR_ROOT/routing-home"
ROUTING_PROTOCOL_ROOT="$TMPDIR_ROOT/routing-protocol"
ROUTING_LINKED_AGENTS="$TMPDIR_ROOT/routing-linked-agents"
make_three_leg_root "$ROUTING_ROOT"
mkdir -p \
    "$ROUTING_PROTOCOL_ROOT/templates/speckit/model-routing" \
    "$ROUTING_ROOT/.claude/skills/speckit-tasks" \
    "$ROUTING_ROOT/.claude/skills/speckit-plan" \
    "$ROUTING_ROOT/.agents/skills/speckit-analyze" \
    "$ROUTING_ROOT/.codex/skills/speckit-implement" \
    "$ROUTING_HOME/.claude/skills/speckit-tasks" \
    "$ROUTING_HOME/.codex/skills/speckit-analyze" \
    "$ROUTING_LINKED_AGENTS/skills/speckit-implement"
for routing_skill in speckit-tasks speckit-implement speckit-analyze; do
    printf '%s\n' \
        '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:START -->' \
        "## Model Routing fixture for $routing_skill" \
        'Full rules: `${AGENT_PROTOCOL_ROOT:-$HOME/.agents}/protocols/openspec-speckit-workflow.md` ("Build Tiers").' \
        '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:END -->' \
        > "$ROUTING_PROTOCOL_ROOT/templates/speckit/model-routing/$routing_skill.md"
done
for routing_skill_file in \
    "$ROUTING_ROOT/.claude/skills/speckit-tasks/SKILL.md" \
    "$ROUTING_ROOT/.claude/skills/speckit-plan/SKILL.md" \
    "$ROUTING_ROOT/.agents/skills/speckit-analyze/SKILL.md" \
    "$ROUTING_ROOT/.codex/skills/speckit-implement/SKILL.md" \
    "$ROUTING_HOME/.claude/skills/speckit-tasks/SKILL.md" \
    "$ROUTING_HOME/.codex/skills/speckit-analyze/SKILL.md" \
    "$ROUTING_LINKED_AGENTS/skills/speckit-implement/SKILL.md"; do
    printf '%s\n' '---' 'name: fixture' '---' '' 'Stock Spec Kit body.' > "$routing_skill_file"
done
ln -s "$ROUTING_LINKED_AGENTS" "$ROUTING_HOME/.agents"

printf '%s\n' 'When: bootstrap maintains the managed shape and model-routing blocks'
export HOME="$ROUTING_HOME"
export AGENT_PROTOCOL_ROOT="$ROUTING_PROTOCOL_ROOT"
if python3 "$SETUP_SCRIPT" \
    --repo "$ROUTING_ROOT" \
    --no-speckit-registration \
    --no-skill-links \
    --preserve-readmes > "$TMPDIR_ROOT/routing-block.log" 2>&1; then
    pass 'bootstrap completes when a user-global skills root is reached through a symlink'
else
    fail 'bootstrap completes when a user-global skills root is reached through a symlink'
    cat "$TMPDIR_ROOT/routing-block.log"
fi

printf '%s\n' 'Then: the three build skills carry the routing block after the shape block, and no other skill does'
ROUTING_TASKS="$ROUTING_ROOT/.claude/skills/speckit-tasks/SKILL.md"
assert_equal "$(grep -A2 -F '<!-- OPENSPEC-SPECKIT-SHAPE:END -->' "$ROUTING_TASKS" | sed -n '3p')" '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:START -->' 'routing block follows the shape block after one blank line'
assert_contains "$ROUTING_TASKS" '## Model Routing fixture for speckit-tasks' 'routing block reaches repo-local Claude speckit-tasks'
assert_contains "$ROUTING_TASKS" '${AGENT_PROTOCOL_ROOT:-$HOME/.agents}/protocols/openspec-speckit-workflow.md' 'repo-local routing block keeps the portable protocol root'
assert_contains "$ROUTING_TASKS" 'Stock Spec Kit body.' 'routing block preserves the skill body'
assert_contains "$ROUTING_ROOT/.agents/skills/speckit-analyze/SKILL.md" '## Model Routing fixture for speckit-analyze' 'routing block reaches repo-local Agents speckit-analyze'
assert_contains "$ROUTING_ROOT/.codex/skills/speckit-implement/SKILL.md" '## Model Routing fixture for speckit-implement' 'routing block reaches repo-local Codex speckit-implement'
assert_not_contains "$ROUTING_ROOT/.claude/skills/speckit-plan/SKILL.md" 'OPENSPEC-SPECKIT-MODEL-ROUTING' 'routing block skips skills outside the build tiers'
assert_contains "$ROUTING_HOME/.claude/skills/speckit-tasks/SKILL.md" "$ROUTING_PROTOCOL_ROOT/protocols/openspec-speckit-workflow.md" 'user-global routing block uses the protocol root as configured'
assert_contains "$ROUTING_HOME/.codex/skills/speckit-analyze/SKILL.md" '## Model Routing fixture for speckit-analyze' 'routing block reaches user-global Codex skills'
assert_not_contains "$ROUTING_LINKED_AGENTS/skills/speckit-implement/SKILL.md" 'OPENSPEC-SPECKIT-MODEL-ROUTING' 'routing block never writes through a symlinked user-global skills root'
assert_not_contains "$ROUTING_LINKED_AGENTS/skills/speckit-implement/SKILL.md" 'OPENSPEC-SPECKIT-SHAPE' 'shape block never writes through a symlinked user-global skills root'
assert_contains "$TMPDIR_ROOT/routing-block.log" 'symlinked ancestor' 'the skipped symlinked skills root is logged'
assert_not_contains "$TMPDIR_ROOT/routing-block.log" 'maintained where the link points' 'the skip log claims nothing about who maintains a symlinked skills root'
assert_contains "$TMPDIR_ROOT/routing-block.log" 'the installer does not write through a symlink' 'the skip log says what the installer does with a symlinked skills root'

printf '%s\n' 'When: bootstrap reruns, then reruns with --no-skill-routing-blocks against a fresh skill'
ROUTING_FIRST="$TMPDIR_ROOT/routing-first.snapshot"
ROUTING_SECOND="$TMPDIR_ROOT/routing-second.snapshot"
snapshot_repo "$ROUTING_ROOT" > "$ROUTING_FIRST"
python3 "$SETUP_SCRIPT" \
    --repo "$ROUTING_ROOT" \
    --no-speckit-registration \
    --no-skill-links \
    --preserve-readmes > "$TMPDIR_ROOT/routing-block-second.log" 2>&1 \
    || fail 'second routing-block bootstrap invocation failed'
snapshot_repo "$ROUTING_ROOT" > "$ROUTING_SECOND"
if cmp -s "$ROUTING_FIRST" "$ROUTING_SECOND"; then
    pass 'managed routing block is idempotent'
else
    fail 'managed routing block changes on rerun'
fi
assert_equal "$(grep -Fc '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:START -->' "$ROUTING_TASKS")" 1 'managed routing block keeps one start marker'
assert_equal "$(grep -Fc '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:END -->' "$ROUTING_TASKS")" 1 'managed routing block keeps one end marker'
mkdir -p "$ROUTING_ROOT/.claude/skills/speckit-implement"
printf '%s\n' '---' 'name: fixture' '---' '' 'Stock Spec Kit body.' > "$ROUTING_ROOT/.claude/skills/speckit-implement/SKILL.md"
python3 "$SETUP_SCRIPT" \
    --repo "$ROUTING_ROOT" \
    --no-speckit-registration \
    --no-skill-links \
    --no-skill-routing-blocks \
    --preserve-readmes > "$TMPDIR_ROOT/routing-block-skipped.log" 2>&1 \
    || fail '--no-skill-routing-blocks bootstrap invocation failed'
assert_not_contains "$ROUTING_ROOT/.claude/skills/speckit-implement/SKILL.md" 'OPENSPEC-SPECKIT-MODEL-ROUTING' '--no-skill-routing-blocks leaves skills alone'
# The scenarios below ran with the shape-block fixture's HOME and protocol root
# before this scenario existed; give them back exactly that environment.
export HOME="$SHAPE_BLOCK_HOME"
export AGENT_PROTOCOL_ROOT="$SHAPE_BLOCK_PROTOCOL_ROOT"

printf '%s\n' 'Given: a home whose ~/.agents is a symlink into a dotfiles checkout, with AGENT_PROTOCOL_ROOT unset and the user-global passes on'
# The shape of a workstation whose ~/.agents links into a new-workstation
# checkout. Each run below sets its environment itself and unsets
# AGENT_PROTOCOL_ROOT, so the installer's own ~/.agents default is what is
# exercised, and the exported environment the later scenarios use is untouched.
STABLE_SPELLING_HOME="$TMPDIR_ROOT/stable-spelling-home"
STABLE_SPELLING_CHECKOUT="$TMPDIR_ROOT/stable-spelling-dotfiles/projects/new-workstation/home/.agents"
STABLE_SPELLING_SPELLING="$STABLE_SPELLING_HOME/.agents"
STABLE_SPELLING_POINTER_REPO="$TMPDIR_ROOT/stable-spelling-pointer-repo"
STABLE_SPELLING_REPO="$TMPDIR_ROOT/stable-spelling-repo"
STABLE_SPELLING_HOME_FIRST="$TMPDIR_ROOT/stable-spelling-home-first.snapshot"
STABLE_SPELLING_HOME_SECOND="$TMPDIR_ROOT/stable-spelling-home-second.snapshot"
mkdir -p \
    "$STABLE_SPELLING_CHECKOUT/skills/ct/bin" \
    "$STABLE_SPELLING_CHECKOUT/skills/speckit-tasks" \
    "$STABLE_SPELLING_CHECKOUT/templates/speckit/model-routing" \
    "$STABLE_SPELLING_HOME/.claude/skills/speckit-tasks" \
    "$STABLE_SPELLING_HOME/.codex/skills/speckit-analyze" \
    "$STABLE_SPELLING_POINTER_REPO" \
    "$STABLE_SPELLING_REPO"
printf '%s\n' 'skill read through a symlinked ~/.agents' > "$STABLE_SPELLING_CHECKOUT/skills/ct/SKILL.md"
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "linked skill script ran"' > "$STABLE_SPELLING_CHECKOUT/skills/ct/bin/run.sh"
chmod 0755 "$STABLE_SPELLING_CHECKOUT/skills/ct/bin/run.sh"
printf '%s\n' '---' 'name: fixture' '---' '' 'Checkout Spec Kit body.' > "$STABLE_SPELLING_CHECKOUT/skills/speckit-tasks/SKILL.md"
for routing_skill in speckit-tasks speckit-implement speckit-analyze; do
    printf '%s\n' \
        '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:START -->' \
        "## Model Routing fixture for $routing_skill" \
        'Full rules: `${AGENT_PROTOCOL_ROOT:-$HOME/.agents}/protocols/openspec-speckit-workflow.md` ("Build Tiers").' \
        '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:END -->' \
        > "$STABLE_SPELLING_CHECKOUT/templates/speckit/model-routing/$routing_skill.md"
done
printf '%s\n' '---' 'name: fixture' '---' '' 'Stock Spec Kit body.' > "$STABLE_SPELLING_HOME/.claude/skills/speckit-tasks/SKILL.md"
printf '%s\n' '---' 'name: fixture' '---' '' 'Stock Spec Kit body.' > "$STABLE_SPELLING_HOME/.codex/skills/speckit-analyze/SKILL.md"
ln -s "$STABLE_SPELLING_CHECKOUT" "$STABLE_SPELLING_SPELLING"
git init -q "$STABLE_SPELLING_POINTER_REPO"
git init -q "$STABLE_SPELLING_REPO"
STABLE_SPELLING_FLAGS=(
    --skip-init
    --no-worktrees
    --no-speckit-registration
    --preserve-readmes
)

printf '%s\n' 'When: bootstrap runs with --no-skill-links, so the skill copy is not reached'
if env -u AGENT_PROTOCOL_ROOT \
    HOME="$STABLE_SPELLING_HOME" \
    OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$STABLE_SPELLING_POINTER_REPO" \
        "${STABLE_SPELLING_FLAGS[@]}" \
        --no-skill-links > "$TMPDIR_ROOT/stable-spelling-pointers.log" 2>&1; then
    pass 'bootstrap without skill links completes when ~/.agents is a symlink'
else
    fail 'bootstrap without skill links completes when ~/.agents is a symlink'
    cat "$TMPDIR_ROOT/stable-spelling-pointers.log"
fi

printf '%s\n' 'Then: every user-global block names ~/.agents as spelled, never the checkout it links into'
STABLE_SPELLING_POINTER_FILES=(
    .codex/AGENTS.md
    .claude/CLAUDE.md
    .config/opencode/AGENTS.md
    .augment/rules/specify-rules.md
    .cursor/rules/specify-rules.mdc
    .gemini/GEMINI.md
    .github/copilot-instructions.md
    .junie/AGENTS.md
    .kilocode/rules/specify-rules.md
    .kimi/KIMI.md
    .qoder/QODER.md
    .qwen/QWEN.md
    .roo/rules/specify-rules.md
    .shai/SHAI.md
    .tabnine/TABNINE.md
    .trae/rules/project_rules.md
    .vibe/agents/specify-agents.md
    .windsurf/rules/specify-rules.md
)
for pointer_file in "${STABLE_SPELLING_POINTER_FILES[@]}"; do
    pointer_path="$STABLE_SPELLING_HOME/$pointer_file"
    assert_contains "$pointer_path" "Read \`$STABLE_SPELLING_SPELLING/AGENTS.md\` for user-global workflow rules" "user-global pointer names the unresolved agent root: $pointer_file"
    assert_not_contains "$pointer_path" '/projects/new-workstation/' "user-global pointer omits the checkout path: $pointer_file"
done
for global_skill in .claude/skills/speckit-tasks .codex/skills/speckit-analyze; do
    global_skill_path="$STABLE_SPELLING_HOME/$global_skill/SKILL.md"
    assert_contains "$global_skill_path" "Full rules: \`$STABLE_SPELLING_SPELLING/protocols/openspec-speckit-workflow.md\` (\"Repository Shape\", \"Worktree Rules\")." "user-global shape block names the unresolved agent root: $global_skill"
    assert_contains "$global_skill_path" "Full rules: \`$STABLE_SPELLING_SPELLING/protocols/openspec-speckit-workflow.md\` (\"Build Tiers\")." "user-global routing block names the unresolved agent root: $global_skill"
    assert_not_contains "$global_skill_path" '/projects/new-workstation/' "user-global shape and routing blocks omit the checkout path: $global_skill"
done
assert_contains "$STABLE_SPELLING_CHECKOUT/AGENTS.md" "\`$STABLE_SPELLING_SPELLING/protocols/openspec-speckit-workflow.md\`" 'the entrypoint written into the checkout names the unresolved agent root'
assert_contains "$STABLE_SPELLING_CHECKOUT/protocols/openspec-speckit-workflow.md" "\`$STABLE_SPELLING_SPELLING/protocols/project-agent-bootstrap.md\`" 'the workflow protocol written into the checkout names the unresolved agent root'
assert_contains "$STABLE_SPELLING_CHECKOUT/protocols/project-agent-bootstrap.md" "\`$STABLE_SPELLING_SPELLING/protocols/openspec-speckit-workflow.md\`" 'the bootstrap protocol written into the checkout names the unresolved agent root'
for protocol_file in AGENTS.md protocols/openspec-speckit-workflow.md protocols/project-agent-bootstrap.md; do
    assert_not_contains "$STABLE_SPELLING_CHECKOUT/$protocol_file" '/projects/new-workstation/' "the file written into the checkout omits the checkout path: $protocol_file"
done
assert_not_contains "$STABLE_SPELLING_CHECKOUT/skills/speckit-tasks/SKILL.md" 'OPENSPEC-SPECKIT-SHAPE' 'the stable spelling still never writes a block through the symlinked skills root'

printf '%s\n' 'When: bootstrap runs in full, copying skills, with ~/.agents a symlink'
snapshot_repo "$STABLE_SPELLING_HOME" > "$STABLE_SPELLING_HOME_FIRST"
if env -u AGENT_PROTOCOL_ROOT \
    HOME="$STABLE_SPELLING_HOME" \
    OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$STABLE_SPELLING_REPO" \
        "${STABLE_SPELLING_FLAGS[@]}" > "$TMPDIR_ROOT/stable-spelling-full.log" 2>&1; then
    pass 'a full bootstrap completes when ~/.agents is a symlink'
else
    fail 'a full bootstrap completes when ~/.agents is a symlink'
    cat "$TMPDIR_ROOT/stable-spelling-full.log"
fi

assert_not_contains "$TMPDIR_ROOT/stable-spelling-full.log" 'Traceback' 'the full bootstrap raises no traceback'
snapshot_repo "$STABLE_SPELLING_HOME" > "$STABLE_SPELLING_HOME_SECOND"
if cmp -s "$STABLE_SPELLING_HOME_FIRST" "$STABLE_SPELLING_HOME_SECOND"; then
    pass 'a full bootstrap leaves every user-global file as the --no-skill-links run wrote it'
else
    fail 'a full bootstrap leaves every user-global file as the --no-skill-links run wrote it'
fi

printf '%s\n' 'Given: a RELATIVE AGENT_PROTOCOL_ROOT, with the installer run from a subdirectory'
# A relative root has no stable spelling: made absolute against the current
# directory it would name <cwd>/../..., so every user-global block must name the
# resolved root instead. Only an absolute root is spelled as given (the linked
# ~/.agents scenario above).
RELATIVE_ROOT_HOME="$TMPDIR_ROOT/relative-root-home"
RELATIVE_ROOT_AGENTS="$TMPDIR_ROOT/relative-root-agents"
RELATIVE_ROOT_CWD="$TMPDIR_ROOT/relative-root-work/sub"
RELATIVE_ROOT_REPO="$TMPDIR_ROOT/relative-root-repo"
RELATIVE_ROOT_VALUE='../../relative-root-agents'
mkdir -p \
    "$RELATIVE_ROOT_AGENTS/templates/speckit/model-routing" \
    "$RELATIVE_ROOT_HOME/.claude/skills/speckit-tasks" \
    "$RELATIVE_ROOT_HOME/.codex/skills/speckit-analyze" \
    "$RELATIVE_ROOT_CWD" \
    "$RELATIVE_ROOT_REPO"
RELATIVE_ROOT_RESOLVED="$(cd "$RELATIVE_ROOT_AGENTS" && pwd -P)"
for routing_skill in speckit-tasks speckit-implement speckit-analyze; do
    printf '%s\n' \
        '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:START -->' \
        "## Model Routing fixture for $routing_skill" \
        'Full rules: `${AGENT_PROTOCOL_ROOT:-$HOME/.agents}/protocols/openspec-speckit-workflow.md` ("Build Tiers").' \
        '<!-- OPENSPEC-SPECKIT-MODEL-ROUTING:END -->' \
        > "$RELATIVE_ROOT_AGENTS/templates/speckit/model-routing/$routing_skill.md"
done
printf '%s\n' '---' 'name: fixture' '---' '' 'Stock Spec Kit body.' > "$RELATIVE_ROOT_HOME/.claude/skills/speckit-tasks/SKILL.md"
printf '%s\n' '---' 'name: fixture' '---' '' 'Stock Spec Kit body.' > "$RELATIVE_ROOT_HOME/.codex/skills/speckit-analyze/SKILL.md"
git init -q "$RELATIVE_ROOT_REPO"
assert_equal "$(cd "$RELATIVE_ROOT_CWD" && cd "$RELATIVE_ROOT_VALUE" && pwd -P)" "$RELATIVE_ROOT_RESOLVED" 'the relative AGENT_PROTOCOL_ROOT names the protocol root when read from the subdirectory'

printf '%s\n' 'When: bootstrap runs from the subdirectory with --no-skill-links'
if (
    cd "$RELATIVE_ROOT_CWD" &&
    env AGENT_PROTOCOL_ROOT="$RELATIVE_ROOT_VALUE" \
        HOME="$RELATIVE_ROOT_HOME" \
        OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
        python3 "$SETUP_SCRIPT" \
            --repo "$RELATIVE_ROOT_REPO" \
            "${STABLE_SPELLING_FLAGS[@]}" \
            --no-skill-links
) > "$TMPDIR_ROOT/relative-root.log" 2>&1; then
    pass 'bootstrap completes with a relative AGENT_PROTOCOL_ROOT'
else
    fail 'bootstrap completes with a relative AGENT_PROTOCOL_ROOT'
    cat "$TMPDIR_ROOT/relative-root.log"
fi

printf '%s\n' 'Then: every user-global block names the resolved protocol root, and none contains /../'
for pointer_file in "${STABLE_SPELLING_POINTER_FILES[@]}"; do
    pointer_path="$RELATIVE_ROOT_HOME/$pointer_file"
    assert_contains "$pointer_path" "Read \`$RELATIVE_ROOT_RESOLVED/AGENTS.md\` for user-global workflow rules" "user-global pointer names the resolved root of a relative AGENT_PROTOCOL_ROOT: $pointer_file"
    assert_not_contains "$pointer_path" '/../' "user-global pointer omits /../ under a relative AGENT_PROTOCOL_ROOT: $pointer_file"
done
for global_skill in .claude/skills/speckit-tasks .codex/skills/speckit-analyze; do
    global_skill_path="$RELATIVE_ROOT_HOME/$global_skill/SKILL.md"
    assert_contains "$global_skill_path" "Full rules: \`$RELATIVE_ROOT_RESOLVED/protocols/openspec-speckit-workflow.md\` (\"Repository Shape\", \"Worktree Rules\")." "user-global shape block names the resolved root of a relative AGENT_PROTOCOL_ROOT: $global_skill"
    assert_contains "$global_skill_path" "Full rules: \`$RELATIVE_ROOT_RESOLVED/protocols/openspec-speckit-workflow.md\` (\"Build Tiers\")." "user-global routing block names the resolved root of a relative AGENT_PROTOCOL_ROOT: $global_skill"
    assert_not_contains "$global_skill_path" '/../' "user-global shape and routing blocks omit /../ under a relative AGENT_PROTOCOL_ROOT: $global_skill"
done
assert_contains "$RELATIVE_ROOT_AGENTS/AGENTS.md" "\`$RELATIVE_ROOT_RESOLVED/protocols/openspec-speckit-workflow.md\`" 'the entrypoint written under a relative AGENT_PROTOCOL_ROOT names the resolved root'
assert_contains "$RELATIVE_ROOT_AGENTS/protocols/openspec-speckit-workflow.md" "\`$RELATIVE_ROOT_RESOLVED/protocols/project-agent-bootstrap.md\`" 'the workflow protocol written under a relative AGENT_PROTOCOL_ROOT names the resolved root'
assert_contains "$RELATIVE_ROOT_AGENTS/protocols/project-agent-bootstrap.md" "\`$RELATIVE_ROOT_RESOLVED/protocols/openspec-speckit-workflow.md\`" 'the bootstrap protocol written under a relative AGENT_PROTOCOL_ROOT names the resolved root'
for protocol_file in AGENTS.md protocols/openspec-speckit-workflow.md protocols/project-agent-bootstrap.md; do
    assert_not_contains "$RELATIVE_ROOT_AGENTS/$protocol_file" '/../' "the file written under a relative AGENT_PROTOCOL_ROOT omits /../: $protocol_file"
done

printf '%s\n' 'Given: a home whose ~/.agents is a symlink into a dotfiles checkout, with AGENT_PROTOCOL_ROOT unset'
# The shape of a workstation whose ~/.agents is a symlink into a dotfiles
# checkout (the source-read case of opensoft/openBenches#148). Each run sets
# its environment itself and unsets AGENT_PROTOCOL_ROOT, so the installer's
# own ~/.agents default is exercised and the exported environment the later
# scenarios use is untouched.
LINKED_AGENTS_HOME="$TMPDIR_ROOT/linked-agents-home"
LINKED_AGENTS_CHECKOUT="$TMPDIR_ROOT/linked-agents-dotfiles/projects/new-workstation/home/.agents"
LINKED_AGENTS_SPELLING="$LINKED_AGENTS_HOME/.agents"
LINKED_AGENTS_REPO="$TMPDIR_ROOT/linked-agents-repo"
mkdir -p \
    "$LINKED_AGENTS_CHECKOUT/skills/ct/bin" \
    "$LINKED_AGENTS_CHECKOUT/skills/speckit-tasks" \
    "$LINKED_AGENTS_HOME" \
    "$LINKED_AGENTS_REPO"
printf '%s\n' 'skill read through a symlinked ~/.agents' > "$LINKED_AGENTS_CHECKOUT/skills/ct/SKILL.md"
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "linked skill script ran"' > "$LINKED_AGENTS_CHECKOUT/skills/ct/bin/run.sh"
chmod 0755 "$LINKED_AGENTS_CHECKOUT/skills/ct/bin/run.sh"
printf '%s\n' '---' 'name: fixture' '---' '' 'Checkout Spec Kit body.' > "$LINKED_AGENTS_CHECKOUT/skills/speckit-tasks/SKILL.md"
ln -s "$LINKED_AGENTS_CHECKOUT" "$LINKED_AGENTS_SPELLING"
git init -q "$LINKED_AGENTS_REPO"
LINKED_AGENTS_FLAGS=(
    --skip-init
    --no-worktrees
    --no-speckit-registration
    --no-global-agent-pointers
    --preserve-readmes
)

printf '%s\n' 'When: bootstrap copies skills with ~/.agents a symlink'
if env -u AGENT_PROTOCOL_ROOT \
    HOME="$LINKED_AGENTS_HOME" \
    OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$LINKED_AGENTS_REPO" \
        "${LINKED_AGENTS_FLAGS[@]}" > "$TMPDIR_ROOT/linked-agents-full.log" 2>&1; then
    pass 'bootstrap completes when ~/.agents is a symlink'
else
    fail 'bootstrap completes when ~/.agents is a symlink'
    cat "$TMPDIR_ROOT/linked-agents-full.log"
fi

printf '%s\n' 'Then: skills are read through the symlink and copied into the repository as regular directories'
LINKED_AGENTS_COPIED_SKILL="$LINKED_AGENTS_REPO/.agents/skills/ct"
assert_regular_directory "$LINKED_AGENTS_COPIED_SKILL" 'a skill read through a symlinked ~/.agents is a regular directory in the repository'
if cmp -s "$LINKED_AGENTS_CHECKOUT/skills/ct/SKILL.md" "$LINKED_AGENTS_COPIED_SKILL/SKILL.md"; then
    pass 'a skill read through a symlinked ~/.agents keeps its source bytes'
else
    fail 'a skill read through a symlinked ~/.agents keeps its source bytes'
fi
assert_equal "$("$LINKED_AGENTS_COPIED_SKILL/bin/run.sh" 2>/dev/null)" 'linked skill script ran' 'a nested executable read through a symlinked ~/.agents runs from the repository'
assert_contains "$LINKED_AGENTS_REPO/.agents/skills/speckit-tasks/SKILL.md" 'Checkout Spec Kit body.' 'a Speckit skill read through a symlinked ~/.agents keeps its body in the repository'
assert_equal "$(find "$LINKED_AGENTS_REPO" -path "$LINKED_AGENTS_REPO/.git" -prune -o -type l -print | wc -l)" 0 'the repository receives no symlink from the symlinked ~/.agents'
assert_contains "$TMPDIR_ROOT/linked-agents-full.log" "copied $LINKED_AGENTS_SPELLING/skills/ct -> $LINKED_AGENTS_COPIED_SKILL" 'the copy log names the skill by its unresolved spelling'
assert_not_contains "$TMPDIR_ROOT/linked-agents-full.log" 'Traceback' 'bootstrap with a symlinked ~/.agents raises no traceback'
assert_equal "$(readlink "$LINKED_AGENTS_SPELLING")" "$LINKED_AGENTS_CHECKOUT" 'the symlinked ~/.agents is left as it was'

printf '%s\n' 'Given: a skill under a symlinked ~/.agents that holds a symlink of its own'
LINKED_INNER_HOME="$TMPDIR_ROOT/linked-inner-home"
LINKED_INNER_CHECKOUT="$TMPDIR_ROOT/linked-inner-dotfiles/.agents"
LINKED_INNER_OUTSIDE="$TMPDIR_ROOT/linked-inner-outside"
LINKED_INNER_REPO="$TMPDIR_ROOT/linked-inner-repo"
mkdir -p "$LINKED_INNER_CHECKOUT/skills/ct" "$LINKED_INNER_HOME" "$LINKED_INNER_OUTSIDE" "$LINKED_INNER_REPO"
printf '%s\n' 'inner skill' > "$LINKED_INNER_CHECKOUT/skills/ct/SKILL.md"
printf '%s\n' 'outside the skill tree' > "$LINKED_INNER_OUTSIDE/secret.txt"
ln -s "$LINKED_INNER_OUTSIDE" "$LINKED_INNER_CHECKOUT/skills/ct/escape"
ln -s "$LINKED_INNER_CHECKOUT" "$LINKED_INNER_HOME/.agents"
git init -q "$LINKED_INNER_REPO"

printf '%s\n' 'When: bootstrap meets it'
if env -u AGENT_PROTOCOL_ROOT \
    HOME="$LINKED_INNER_HOME" \
    OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
    python3 "$SETUP_SCRIPT" \
        --repo "$LINKED_INNER_REPO" \
        "${LINKED_AGENTS_FLAGS[@]}" > "$TMPDIR_ROOT/linked-inner.log" 2>&1; then
    fail 'a symlink inside a skill under a symlinked ~/.agents is still refused'
else
    pass 'a symlink inside a skill under a symlinked ~/.agents is still refused'
fi

printf '%s\n' 'Then: the in-skill symlink is never followed'
assert_contains "$TMPDIR_ROOT/linked-inner.log" "symlink found at $LINKED_INNER_HOME/.agents/skills/ct/escape" 'the refusal names the in-skill symlink'
assert_not_contains "$TMPDIR_ROOT/linked-inner.log" 'Traceback' 'the in-skill symlink refusal raises no traceback'
assert_not_exists "$LINKED_INNER_REPO/.agents/skills/ct" 'a refused skill under a symlinked ~/.agents leaves no destination'

printf '%s\n' 'Given: a skill source under a symlinked ancestor, destinations a symlink would redirect, and a source that changes mid-read'
if python3 - "$SETUP_SCRIPT" "$TMPDIR_ROOT/linked-source-safety" <<'PY'
from contextlib import contextmanager, redirect_stdout
import errno
import io
import os
from pathlib import Path
import runpy
import signal
import socket
import subprocess
import sys
import time
from types import SimpleNamespace

namespace = runpy.run_path(sys.argv[1], run_name="setup_openspeckit_test")
link_or_copy_skill = namespace["link_or_copy_skill"]
tool_globals = link_or_copy_skill.__globals__
fixture_root = Path(sys.argv[2])
fixture_root.mkdir()
failures = 0


def check(condition, label):
    global failures
    if condition:
        print(f"PASS: {label}")
    else:
        print(f"FAIL: {label}")
        failures += 1


def expect_refusal(action, label):
    global failures
    try:
        action()
    except SystemExit:
        print(f"PASS: {label}")
    except Exception as exc:
        print(f"FAIL: {label}: unexpected {type(exc).__name__}: {exc}")
        failures += 1
    else:
        print(f"FAIL: {label}: the unsafe path was accepted")
        failures += 1


def expect_logged_skip(action, label):
    """The call returns, logs a skip, and raises nothing."""
    global failures
    captured = io.StringIO()
    try:
        with redirect_stdout(captured):
            action()
    except BaseException as exc:
        print(f"FAIL: {label}: unexpected {type(exc).__name__}: {exc}")
        failures += 1
        return ""
    output = captured.getvalue()
    check("skipped " in output, f"{label} (log: {output.strip()!r})")
    return output


def tree_state(root):
    return sorted(
        (
            path.relative_to(root).as_posix(),
            path.is_symlink(),
            path.read_bytes() if path.is_file() and not path.is_symlink() else None,
        )
        for path in root.rglob("*")
    )


def make_checkout(name):
    checkout = fixture_root / name
    (checkout / "skills" / "ct" / "nested").mkdir(parents=True)
    (checkout / "skills" / "ct" / "SKILL.md").write_text("linked skill\n", encoding="utf-8")
    (checkout / "skills" / "ct" / "nested" / "data.txt").write_text("data\n", encoding="utf-8")
    return checkout


def linked_home(name, checkout):
    home = fixture_root / name
    home.mkdir()
    (home / ".agents").symlink_to(checkout, target_is_directory=True)
    return home


checkout = make_checkout("checkout")
(checkout / "skills" / "linked-skill").symlink_to(checkout / "skills" / "ct", target_is_directory=True)
home = linked_home("home", checkout)
linked_source = home / ".agents" / "skills" / "ct"

plain_destination = fixture_root / "plain-repo" / ".agents" / "skills" / "ct"
try:
    link_or_copy_skill(linked_source, plain_destination, False, False)
except Exception as exc:
    check(False, f"linked-source: a skill under a symlinked ancestor is copied ({type(exc).__name__}: {exc})")
else:
    check(
        plain_destination.is_dir()
        and not plain_destination.is_symlink()
        and (plain_destination / "nested" / "data.txt").read_text(encoding="utf-8") == "data\n",
        "linked-source: a skill under a symlinked ancestor is copied",
    )

dry_destination = fixture_root / "dry-repo" / ".agents" / "skills" / "ct"
try:
    link_or_copy_skill(linked_source, dry_destination, True, False)
except Exception as exc:
    check(False, f"linked-source: a dry run under a symlinked ancestor completes ({type(exc).__name__}: {exc})")
else:
    check(not (fixture_root / "dry-repo").exists(), "linked-source: a dry run under a symlinked ancestor writes nothing")

parent_case = fixture_root / "symlinked-destination-parent"
parent_external = parent_case / "external-skills"
parent_external.mkdir(parents=True)
(parent_external / "sentinel.txt").write_text("external\n", encoding="utf-8")
(parent_case / "repo" / ".agents").mkdir(parents=True)
parent_link = parent_case / "repo" / ".agents" / "skills"
parent_link.symlink_to(parent_external, target_is_directory=True)
parent_before = tree_state(parent_external)
expect_refusal(
    lambda: link_or_copy_skill(linked_source, parent_link / "ct", False, True),
    "linked-source: a symlinked destination parent still fails closed",
)
check(tree_state(parent_external) == parent_before, "linked-source: the symlinked destination parent's target is untouched")
check(parent_link.is_symlink(), "linked-source: the symlinked destination parent stays a symlink")

nested_case = fixture_root / "nested-destination-symlink"
nested_destination = nested_case / "repo" / ".agents" / "skills" / "ct"
nested_destination.mkdir(parents=True)
nested_external = nested_case / "external.txt"
nested_external.write_text("old\n", encoding="utf-8")
(nested_destination / "linked.txt").symlink_to(nested_external)
expect_refusal(
    lambda: link_or_copy_skill(linked_source, nested_destination, False, True),
    "linked-source: a nested destination symlink still fails closed under force",
)
check(nested_external.read_text(encoding="utf-8") == "old\n", "linked-source: the nested destination symlink's target is untouched")

leaf_case = fixture_root / "symlinked-destination-leaf"
leaf_external = leaf_case / "external-skill"
leaf_external.mkdir(parents=True)
(leaf_external / "SKILL.md").write_text("external skill\n", encoding="utf-8")
(leaf_case / "repo" / ".agents" / "skills").mkdir(parents=True)
leaf_link = leaf_case / "repo" / ".agents" / "skills" / "ct"
leaf_link.symlink_to(leaf_external, target_is_directory=True)
leaf_before = tree_state(leaf_external)
try:
    link_or_copy_skill(linked_source, leaf_link, False, False)
except Exception as exc:
    check(False, f"linked-source: a symlinked destination is replaced by a regular directory, as before ({type(exc).__name__}: {exc})")
else:
    check(
        leaf_link.is_dir()
        and not leaf_link.is_symlink()
        and (leaf_link / "SKILL.md").read_text(encoding="utf-8") == "linked skill\n",
        "linked-source: a symlinked destination is replaced by a regular directory, as before",
    )
check(tree_state(leaf_external) == leaf_before, "linked-source: the replaced destination symlink's target is untouched")

leaf_skill_destination = fixture_root / "leaf-skill-repo" / ".agents" / "skills" / "linked-skill"
expect_refusal(
    lambda: link_or_copy_skill(home / ".agents" / "skills" / "linked-skill", leaf_skill_destination, False, False),
    "linked-source: a skill directory that is itself a symlink is still refused",
)
check(not (fixture_root / "leaf-skill-repo").exists(), "linked-source: a refused symlinked skill directory leaves no destination")

inner_checkout = make_checkout("inner-checkout")
inner_outside = fixture_root / "inner-outside"
inner_outside.mkdir()
(inner_outside / "secret.txt").write_text("outside\n", encoding="utf-8")
(inner_checkout / "skills" / "ct" / "escape").symlink_to(inner_outside, target_is_directory=True)
inner_home = linked_home("inner-home", inner_checkout)
inner_destination = fixture_root / "inner-repo" / ".agents" / "skills" / "ct"
expect_refusal(
    lambda: link_or_copy_skill(inner_home / ".agents" / "skills" / "ct", inner_destination, False, False),
    "linked-source: a symlink inside a skill under a symlinked ancestor is still refused",
)
check(not (fixture_root / "inner-repo").exists(), "linked-source: a refused skill under a symlinked ancestor leaves no destination")

# Races: the source changes after its tree is listed and before it is read.
# The listing is wrapped so the change lands in exactly that window.
original_entries = tool_globals["safe_source_tree_entries"]


def listing_then(change):
    def wrapped(path):
        entries = original_entries(path)
        change()
        return entries
    return wrapped


ancestor_checkout = make_checkout("ancestor-race-checkout")
ancestor_home = linked_home("ancestor-race-home", ancestor_checkout)
ancestor_moved = fixture_root / "ancestor-race-moved-skills"


def swap_ancestor_for_symlink():
    (ancestor_checkout / "skills").rename(ancestor_moved)
    (ancestor_checkout / "skills").symlink_to(ancestor_moved, target_is_directory=True)


ancestor_destination = fixture_root / "ancestor-race-repo" / ".agents" / "skills" / "ct"
tool_globals["safe_source_tree_entries"] = listing_then(swap_ancestor_for_symlink)
try:
    expect_logged_skip(
        lambda: link_or_copy_skill(ancestor_home / ".agents" / "skills" / "ct", ancestor_destination, False, False),
        "linked-source race: a skills root swapped for a symlink after listing is a logged skip",
    )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
check(not (fixture_root / "ancestor-race-repo").exists(), "linked-source race: the skipped skill leaves no destination")

leaf_race_checkout = make_checkout("leaf-race-checkout")
leaf_race_home = linked_home("leaf-race-home", leaf_race_checkout)
leaf_race_outside = fixture_root / "leaf-race-outside.txt"
leaf_race_outside.write_text("outside\n", encoding="utf-8")


def swap_file_for_symlink():
    data = leaf_race_checkout / "skills" / "ct" / "nested" / "data.txt"
    data.unlink()
    data.symlink_to(leaf_race_outside)


leaf_race_destination = fixture_root / "leaf-race-repo" / ".agents" / "skills" / "ct"
tool_globals["safe_source_tree_entries"] = listing_then(swap_file_for_symlink)
try:
    expect_logged_skip(
        lambda: link_or_copy_skill(leaf_race_home / ".agents" / "skills" / "ct", leaf_race_destination, False, False),
        "linked-source race: a skill file swapped for a symlink after listing is a logged skip",
    )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
check(not (fixture_root / "leaf-race-repo").exists(), "linked-source race: the skill whose file was swapped leaves no destination")

# Only a symlink or a change met while reading a source is a logged skip. Every
# other error must stop the run as it did before the skip existed. The errors
# are injected, so the cases hold for any uid (a mode-000 file is still
# readable by root).
source_changed_error = tool_globals.get("SourceChangedError")
check(
    isinstance(source_changed_error, type) and issubclass(source_changed_error, OSError),
    "skip-only-links: the substituted and non-regular refusals have their own OSError type",
)

real_open = os.open
descriptor_directory = Path("/dev/fd")


class OpenHung(Exception):
    """Not an OSError, so the tool cannot mistake a hung open for a skip."""


@contextmanager
def hang_guard(seconds):
    def on_alarm(signum, frame):
        raise OpenHung(f"no return within {seconds} s")

    previous = signal.signal(signal.SIGALRM, on_alarm)
    signal.alarm(seconds)
    try:
        yield
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, previous)


def open_descriptor_count():
    if not descriptor_directory.is_dir():
        return None
    return len(os.listdir(descriptor_directory))


def expect_error(action, error_type, label, code=None):
    """The call raises error_type (with errno code, if given) and logs no skip."""
    global failures
    captured = io.StringIO()
    try:
        with redirect_stdout(captured):
            action()
    except error_type as exc:
        output = captured.getvalue()
        check(
            "skipped " not in output and (code is None or exc.errno == code),
            f"{label} ({type(exc).__name__}: {exc}; log: {output.strip()!r})",
        )
        return exc
    except BaseException as exc:
        print(f"FAIL: {label}: unexpected {type(exc).__name__}: {exc}")
        failures += 1
    else:
        print(f"FAIL: {label}: nothing was raised (log: {captured.getvalue().strip()!r})")
        failures += 1
    return None


def failing_open(name, error, hits):
    def fake_open(path, flags, mode=0o777, *, dir_fd=None):
        if dir_fd is not None and path == name:
            hits.append(path)
            raise error
        return real_open(path, flags, mode, dir_fd=dir_fd)

    return fake_open


def run_with_injected_open(case, name, error, label, force=False, existing=False):
    """Make opening `name` under a directory fail with `error`, then copy a skill."""
    checkout = make_checkout(f"{case}-checkout")
    home = linked_home(f"{case}-home", checkout)
    repo = fixture_root / f"{case}-repo"
    destination = repo / ".agents" / "skills" / "ct"
    if existing:
        destination.mkdir(parents=True)
        (destination / "old.txt").write_text("existing\n", encoding="utf-8")
    state_before = tree_state(destination) if existing else None
    hits = []
    descriptors_before = open_descriptor_count()
    os.open = failing_open(name, error, hits)
    try:
        expect_error(
            lambda: link_or_copy_skill(home / ".agents" / "skills" / "ct", destination, False, force),
            type(error),
            label,
            error.errno,
        )
    finally:
        os.open = real_open
    check(len(hits) == 1, f"{label}: the injected error was reached once")
    check(open_descriptor_count() == descriptors_before, f"{label}: no descriptor is left open")
    if existing:
        check(tree_state(destination) == state_before, f"{label}: the existing destination is untouched")
    else:
        check(not repo.exists(), f"{label}: no destination is left")


for code in (errno.EACCES, errno.EPERM, errno.EMFILE, errno.ENFILE, errno.EIO):
    run_with_injected_open(
        f"nonrace-{errno.errorcode[code].lower()}",
        "data.txt",
        OSError(code, os.strerror(code), "data.txt"),
        f"skip-only-links: {errno.errorcode[code]} opening a source file is not a skip",
    )

run_with_injected_open(
    "nonrace-directory",
    "ct",
    PermissionError(errno.EACCES, os.strerror(errno.EACCES), "ct"),
    "skip-only-links: a directory on the source path that cannot be opened is not a skip",
)
run_with_injected_open(
    "nonrace-force",
    "data.txt",
    PermissionError(errno.EACCES, os.strerror(errno.EACCES), "data.txt"),
    "skip-only-links: a permission error under force is not a skip",
    force=True,
    existing=True,
)

# The listing is the first read of the source. A permission error there
# propagates; a source that vanished is a logged skip.
def listing_raises(error):
    def wrapped(path):
        raise error

    return wrapped


listing_checkout = make_checkout("listing-error-checkout")
listing_home = linked_home("listing-error-home", listing_checkout)
for case, error, expected in (
    ("listing-eacces", PermissionError(errno.EACCES, os.strerror(errno.EACCES), "ct"), PermissionError),
    ("listing-eio", OSError(errno.EIO, os.strerror(errno.EIO), "ct"), OSError),
):
    listing_destination = fixture_root / f"{case}-repo" / ".agents" / "skills" / "ct"
    tool_globals["safe_source_tree_entries"] = listing_raises(error)
    try:
        expect_error(
            lambda: link_or_copy_skill(listing_home / ".agents" / "skills" / "ct", listing_destination, False, False),
            expected,
            f"skip-only-links: {errno.errorcode[error.errno]} while listing a source propagates",
            error.errno,
        )
    finally:
        tool_globals["safe_source_tree_entries"] = original_entries
    check(not (fixture_root / f"{case}-repo").exists(), f"skip-only-links: {errno.errorcode[error.errno]} while listing leaves no destination")

vanished_destination = fixture_root / "listing-enoent-repo" / ".agents" / "skills" / "ct"
tool_globals["safe_source_tree_entries"] = listing_raises(FileNotFoundError(errno.ENOENT, os.strerror(errno.ENOENT), "ct"))
try:
    expect_logged_skip(
        lambda: link_or_copy_skill(listing_home / ".agents" / "skills" / "ct", vanished_destination, False, False),
        "skip-only-links: a source that vanished while it was listed is a logged skip",
    )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
check(not (fixture_root / "listing-enoent-repo").exists(), "skip-only-links: the vanished source leaves no destination")

# A symlink loop in the skills root's path is a link met while reading.
loop_home = fixture_root / "loop-home"
loop_home.mkdir()
(loop_home / ".agents").symlink_to(".agents")
loop_destination = fixture_root / "loop-repo" / ".agents" / "skills" / "ct"
expect_logged_skip(
    lambda: link_or_copy_skill(loop_home / ".agents" / "skills" / "ct", loop_destination, False, False),
    "skip-only-links: a symlink loop in the skills root's path is a logged skip",
)
check(not (fixture_root / "loop-repo").exists(), "skip-only-links: the symlink loop leaves no destination")

def run_and_capture(action):
    """Run the action: return the error it raised (or None) and what it logged."""
    captured = io.StringIO()
    error = None
    try:
        with redirect_stdout(captured):
            action()
    except BaseException as exc:
        error = exc
    return error, captured.getvalue()


# The listing walks the tree with os.walk and an onerror that re-raises, in the
# order sorted(rglob("*")) gave. Path.rglob passes silently over a folder it
# cannot read, so a skill with an unreadable subfolder was copied without that
# folder's files and the run exited 0.
source_tree_paths = tool_globals.get("source_tree_paths")
listing_tree = fixture_root / "listing-tree"
(listing_tree / "a" / "b").mkdir(parents=True)
(listing_tree / "a" / "b" / "c.txt").write_text("nested\n", encoding="utf-8")
(listing_tree / "a" / "d.txt").write_text("d\n", encoding="utf-8")
(listing_tree / "a-b.txt").write_text("a-b\n", encoding="utf-8")
(listing_tree / "a.txt").write_text("a\n", encoding="utf-8")
(listing_tree / ".hidden").write_text("hidden\n", encoding="utf-8")
(listing_tree / "empty").mkdir()
(listing_tree / "z").mkdir()
(listing_tree / "z" / "to-file").symlink_to("../a.txt")
(listing_tree / "z" / "to-dir").symlink_to("../a", target_is_directory=True)
(listing_tree / "z" / "dangling").symlink_to("nowhere")
(listing_tree / "z" / "loop").symlink_to("loop")
old_listing = sorted(listing_tree.rglob("*"))
if callable(source_tree_paths):
    new_listing = source_tree_paths(listing_tree)
    check(
        new_listing == old_listing and len(old_listing) == 13,
        "tree listing: a readable tree with nested folders and symlinks lists the same paths in the same order as rglob",
    )
    check(
        listing_tree / "z" / "to-dir" in new_listing
        and listing_tree / "z" / "to-dir" / "b" not in new_listing,
        "tree listing: a symlink to a folder is listed and not followed",
    )
else:
    check(False, "tree listing: the listing is a function of its own")
first_listed_symlink = next(path for path in old_listing if path.is_symlink())
try:
    original_entries(listing_tree)
except SystemExit as exc:
    check(
        f"symlink found at {first_listed_symlink}" in str(exc),
        "tree listing: the refusal names the first symlink in listing order",
    )
else:
    check(False, "tree listing: a tree with symlinks is refused")
plain_entries = original_entries(listing_tree / "a")
check(
    [entry.path for entry in plain_entries] == sorted((listing_tree / "a").rglob("*"))
    and all(entry.mode == entry.path.lstat().st_mode for entry in plain_entries),
    "tree listing: a readable tree without a symlink gives the entries rglob gave, with their modes",
)

if os.geteuid() == 0:
    print("SKIP: a mode-000 folder is still readable by root")
else:
    unreadable_checkout = make_checkout("unreadable-folder-checkout")
    unreadable_home = linked_home("unreadable-folder-home", unreadable_checkout)
    unreadable_folder = unreadable_checkout / "skills" / "ct" / "private"
    unreadable_folder.mkdir()
    (unreadable_folder / "secret.txt").write_text("secret\n", encoding="utf-8")
    unreadable_folder.chmod(0)
    unreadable_skill = unreadable_home / ".agents" / "skills" / "ct"
    unreadable_destination = fixture_root / "unreadable-folder-repo" / ".agents" / "skills" / "ct"
    try:
        listing_error = expect_error(
            lambda: original_entries(unreadable_checkout / "skills" / "ct"),
            PermissionError,
            "tree listing: a folder that cannot be read stops the listing",
            errno.EACCES,
        )
        check(
            listing_error is not None and listing_error.filename == str(unreadable_folder),
            "tree listing: the error names the folder that cannot be read",
        )
        skill_error, skill_output = run_and_capture(
            lambda: link_or_copy_skill(unreadable_skill, unreadable_destination, False, False)
        )
        check(
            isinstance(skill_error, PermissionError)
            and skill_error.filename == str(unreadable_folder)
            and "skipped " not in skill_output,
            f"tree listing: a skill with a folder that cannot be read stops the run, not a skip (log: {skill_output.strip()!r})",
        )
        check(
            f"stopped {unreadable_skill}: " in skill_output and str(unreadable_folder) in skill_output,
            "stopped line: a listing error names the skill and the folder",
        )
        check(not (fixture_root / "unreadable-folder-repo").exists(), "tree listing: the skill with a folder that cannot be read leaves no destination")
    finally:
        unreadable_folder.chmod(0o755)

# The same stop at any uid, root included: the folder read is injected to fail,
# with os.scandir patched as the tool's code sees it, since a mode-000 folder is
# still readable by root and the case above does not run there.
injected_checkout = make_checkout("injected-folder-checkout")
injected_home = linked_home("injected-folder-home", injected_checkout)
injected_skill = injected_home / ".agents" / "skills" / "ct"
injected_folder = injected_checkout / "skills" / "ct" / "nested"
injected_destination = fixture_root / "injected-folder-repo" / ".agents" / "skills" / "ct"
tool_os = tool_globals["os"]
real_scandir = tool_os.scandir
injected_reads = []


def scandir_failing_for(folder):
    def fake_scandir(path="."):
        if os.fspath(path) == str(folder):
            injected_reads.append(os.fspath(path))
            raise PermissionError(errno.EACCES, os.strerror(errno.EACCES), str(folder))
        return real_scandir(path)

    return fake_scandir


tool_os.scandir = scandir_failing_for(injected_folder)
try:
    injected_listing_error = expect_error(
        lambda: original_entries(injected_checkout / "skills" / "ct"),
        PermissionError,
        "tree listing: an injected permission error at a folder read stops the listing",
        errno.EACCES,
    )
    injected_skill_error, injected_skill_output = run_and_capture(
        lambda: link_or_copy_skill(injected_skill, injected_destination, False, False)
    )
finally:
    tool_os.scandir = real_scandir
check(len(injected_reads) >= 2, f"tree listing: the injected folder read was reached by both calls ({len(injected_reads)} reads)")
check(
    injected_listing_error is not None and injected_listing_error.filename == str(injected_folder),
    "tree listing: the injected error propagates out of the listing and names the folder",
)
check(
    isinstance(injected_skill_error, PermissionError)
    and injected_skill_error.filename == str(injected_folder)
    and "skipped " not in injected_skill_output
    and "copied " not in injected_skill_output,
    f"tree listing: the injected error stops a skill copy, not a skip (log: {injected_skill_output.strip()!r})",
)
check(
    f"stopped {injected_skill}: " in injected_skill_output,
    "stopped line: an injected listing error names the skill",
)
check(not (fixture_root / "injected-folder-repo").exists(), "tree listing: the skill whose folder read failed leaves no destination")

# A stopped run names the skill: the line logged before the error propagates.
stopped_listing_error = PermissionError(errno.EACCES, os.strerror(errno.EACCES), "ct")
stopped_listing_skill = listing_home / ".agents" / "skills" / "ct"
tool_globals["safe_source_tree_entries"] = listing_raises(stopped_listing_error)
try:
    stopped_error, stopped_output = run_and_capture(
        lambda: link_or_copy_skill(
            stopped_listing_skill, fixture_root / "stopped-listing-repo" / ".agents" / "skills" / "ct", False, False
        )
    )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
check(stopped_error is stopped_listing_error, "stopped line: the listing error still propagates as it was")
check(
    f"stopped {stopped_listing_skill}: {stopped_listing_error}" in stopped_output and "skipped " not in stopped_output,
    f"stopped line: an error while listing a source names the skill (log: {stopped_output.strip()!r})",
)

# More races: a file removed, and a named pipe swapped in, after the listing.
# The pipe case must not hang: a listed regular file's open used to block until
# a writer appeared, so the whole case runs under an alarm and a hang is a FAIL.
gone_checkout = make_checkout("gone-race-checkout")
gone_home = linked_home("gone-race-home", gone_checkout)


def remove_file():
    (gone_checkout / "skills" / "ct" / "nested" / "data.txt").unlink()


gone_destination = fixture_root / "gone-race-repo" / ".agents" / "skills" / "ct"
tool_globals["safe_source_tree_entries"] = listing_then(remove_file)
try:
    expect_logged_skip(
        lambda: link_or_copy_skill(gone_home / ".agents" / "skills" / "ct", gone_destination, False, False),
        "linked-source race: a skill file removed after listing is a logged skip",
    )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
check(not (fixture_root / "gone-race-repo").exists(), "linked-source race: the skill whose file was removed leaves no destination")

fifo_checkout = make_checkout("fifo-race-checkout")
fifo_home = linked_home("fifo-race-home", fifo_checkout)


def swap_file_for_fifo():
    data = fifo_checkout / "skills" / "ct" / "nested" / "data.txt"
    data.unlink()
    os.mkfifo(data)


fifo_destination = fixture_root / "fifo-race-repo" / ".agents" / "skills" / "ct"
fifo_descriptors_before = open_descriptor_count()
tool_globals["safe_source_tree_entries"] = listing_then(swap_file_for_fifo)
try:
    with hang_guard(10):
        fifo_output = expect_logged_skip(
            lambda: link_or_copy_skill(fifo_home / ".agents" / "skills" / "ct", fifo_destination, False, False),
            "linked-source race: a skill file swapped for a named pipe after listing is a logged skip",
        )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
# The pipe may take the freed inode of the file it replaced, so either refusal can name it.
check(
    "Refusing substituted source file" in fifo_output or "Refusing to copy non-regular source file" in fifo_output,
    "linked-source race: the skip names the refused source file",
)
check(not (fixture_root / "fifo-race-repo").exists(), "linked-source race: the skill whose file became a pipe leaves no destination")
check(open_descriptor_count() == fifo_descriptors_before, "linked-source race: the pipe case leaves no descriptor open")

# A Unix socket swapped in after the listing is skipped like a named pipe. A
# socket is not opened (ENXIO), where a named pipe opens and is then refused, so
# its errno is in the set of link-or-change errors too.
socket_checkout = make_checkout("socket-race-checkout")
socket_home = linked_home("socket-race-home", socket_checkout)
kept_sockets = []


def swap_file_for_socket():
    data = socket_checkout / "skills" / "ct" / "nested" / "data.txt"
    data.unlink()
    # Bound by a relative name: a fixture path can be longer than sun_path.
    previous_directory = os.getcwd()
    os.chdir(data.parent)
    try:
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(data.name)
    finally:
        os.chdir(previous_directory)
    kept_sockets.append(server)


socket_destination = fixture_root / "socket-race-repo" / ".agents" / "skills" / "ct"
socket_descriptors_before = open_descriptor_count()
tool_globals["safe_source_tree_entries"] = listing_then(swap_file_for_socket)
try:
    with hang_guard(10):
        expect_logged_skip(
            lambda: link_or_copy_skill(socket_home / ".agents" / "skills" / "ct", socket_destination, False, False),
            "linked-source race: a skill file swapped for a Unix socket after listing is a logged skip",
        )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
    for kept_socket in kept_sockets:
        kept_socket.close()
check(not (fixture_root / "socket-race-repo").exists(), "linked-source race: the skill whose file became a socket leaves no destination")
check(open_descriptor_count() == socket_descriptors_before, "linked-source race: the socket case leaves no descriptor open")
check(
    tool_globals["is_link_or_change"](OSError(errno.ENXIO, os.strerror(errno.ENXIO), "data.txt")),
    "linked-source race: ENXIO is a link-or-change error",
)

# A logged skip under force leaves what is already at the destination alone.
force_checkout = make_checkout("force-skip-checkout")
force_home = linked_home("force-skip-home", force_checkout)
force_outside = fixture_root / "force-skip-outside.txt"
force_outside.write_text("outside\n", encoding="utf-8")


def swap_file_for_outside_symlink():
    data = force_checkout / "skills" / "ct" / "nested" / "data.txt"
    data.unlink()
    data.symlink_to(force_outside)


force_destination = fixture_root / "force-skip-repo" / ".agents" / "skills" / "ct"
force_destination.mkdir(parents=True)
(force_destination / "old.txt").write_text("existing\n", encoding="utf-8")
force_before = tree_state(force_destination)
tool_globals["safe_source_tree_entries"] = listing_then(swap_file_for_outside_symlink)
try:
    expect_logged_skip(
        lambda: link_or_copy_skill(force_home / ".agents" / "skills" / "ct", force_destination, False, True),
        "linked-source race: a skip under force is still a logged skip",
    )
finally:
    tool_globals["safe_source_tree_entries"] = original_entries
check(tree_state(force_destination) == force_before, "linked-source race: a skip under force leaves the existing destination intact")

# The two refusals, and the non-blocking open, called directly.
open_source_file = tool_globals["open_source_file"]
SourceTreeEntry = tool_globals["SourceTreeEntry"]
direct_root = fixture_root / "direct-open"
direct_root.mkdir()
regular_file = direct_root / "regular.bin"
regular_file.write_bytes(bytes(range(256)) * 16)
regular_stat = regular_file.lstat()
regular_entry = SourceTreeEntry(
    path=regular_file, mode=regular_stat.st_mode, device=regular_stat.st_dev, inode=regular_stat.st_ino
)
try:
    regular_descriptor = open_source_file(regular_entry)
except BaseException as exc:
    check(False, f"skip-only-links: a listed regular file opens ({type(exc).__name__}: {exc})")
else:
    try:
        check(not os.get_blocking(regular_descriptor), "skip-only-links: a source file is opened without blocking")
        check(os.read(regular_descriptor, 1 << 20) == regular_file.read_bytes(), "skip-only-links: a regular file reads the same through the non-blocking descriptor")
    finally:
        os.close(regular_descriptor)

substituted_entry = SourceTreeEntry(
    path=regular_file, mode=regular_stat.st_mode, device=regular_stat.st_dev, inode=regular_stat.st_ino + 1
)
direct_before = open_descriptor_count()
substituted_error = expect_error(
    lambda: open_source_file(substituted_entry),
    source_changed_error or (),
    "skip-only-links: a substituted source file raises SourceChangedError",
)
check(substituted_error is not None and "Refusing substituted source file" in str(substituted_error), "skip-only-links: the substituted refusal keeps its message")

direct_fifo = direct_root / "pipe"
os.mkfifo(direct_fifo)
fifo_stat = direct_fifo.lstat()
fifo_entry = SourceTreeEntry(
    path=direct_fifo, mode=fifo_stat.st_mode, device=fifo_stat.st_dev, inode=fifo_stat.st_ino
)
with hang_guard(10):
    non_regular_error = expect_error(
        lambda: open_source_file(fifo_entry),
        source_changed_error or (),
        "skip-only-links: a non-regular source file raises SourceChangedError",
    )
check(non_regular_error is not None and "Refusing to copy non-regular source file" in str(non_regular_error), "skip-only-links: the non-regular refusal keeps its message")
check(open_descriptor_count() == direct_before, "skip-only-links: the two refusals close the descriptor they opened")

# A file under a lease. The source is opened with O_NONBLOCK, so a regular file
# under a lease (a Samba oplock, an NFS delegation) fails at once with
# BlockingIOError, where a blocking open waits for the lease holder to give the
# lease up. The open is retried for as long as a blocking open could have
# waited, with a margin, then the error propagates.
real_lease_break_seconds = tool_globals.get("lease_break_seconds")


def flaky_open(name, failures, hits):
    """os.open raising BlockingIOError for the first `failures` opens of `name` (all, if None)."""
    def fake_open(path, flags, mode=0o777, *, dir_fd=None):
        if dir_fd is not None and path == name:
            hits.append(path)
            if failures is None or len(hits) <= failures:
                raise BlockingIOError(errno.EAGAIN, os.strerror(errno.EAGAIN), path)
        return real_open(path, flags, mode, dir_fd=dir_fd)

    return fake_open


retry_checkout = make_checkout("lease-retry-checkout")
retry_home = linked_home("lease-retry-home", retry_checkout)
retry_destination = fixture_root / "lease-retry-repo" / ".agents" / "skills" / "ct"
retry_hits = []
retry_descriptors_before = open_descriptor_count()
os.open = flaky_open("data.txt", 3, retry_hits)
try:
    retry_error, retry_output = run_and_capture(
        lambda: link_or_copy_skill(retry_home / ".agents" / "skills" / "ct", retry_destination, False, False)
    )
finally:
    os.open = real_open
check(
    retry_error is None
    and (retry_destination / "nested" / "data.txt").read_bytes() == b"data\n"
    and (retry_destination / "SKILL.md").read_bytes() == b"linked skill\n",
    f"lease: a file whose first opens fail with BlockingIOError is still copied ({type(retry_error).__name__ if retry_error else 'no error'}: {retry_error})",
)
check(len(retry_hits) == 4, f"lease: the open was retried until it went through ({len(retry_hits)} opens)")
check("skipped " not in retry_output and "stopped " not in retry_output, "lease: a retried open logs neither a skip nor a stop")
check(open_descriptor_count() == retry_descriptors_before, "lease: the retried open leaves no descriptor open")

persistent_checkout = make_checkout("lease-persistent-checkout")
persistent_home = linked_home("lease-persistent-home", persistent_checkout)
persistent_skill = persistent_home / ".agents" / "skills" / "ct"
persistent_hits = []
persistent_descriptors_before = open_descriptor_count()
# The bound is lowered so the case does not wait the kernel's 45 seconds (the
# margin on it still applies). A retry that never ends fails under the guard,
# where it would hang until the job's own timeout.
tool_globals["lease_break_seconds"] = lambda: 0.3
os.open = flaky_open("data.txt", None, persistent_hits)
persistent_started = time.monotonic()
try:
    with hang_guard(10):
        persistent_error, persistent_output = run_and_capture(
            lambda: link_or_copy_skill(
                persistent_skill, fixture_root / "lease-persistent-repo" / ".agents" / "skills" / "ct", False, False
            )
        )
finally:
    os.open = real_open
    if real_lease_break_seconds is not None:
        tool_globals["lease_break_seconds"] = real_lease_break_seconds
    else:
        del tool_globals["lease_break_seconds"]
persistent_elapsed = time.monotonic() - persistent_started
check(
    isinstance(persistent_error, BlockingIOError) and persistent_error.errno == errno.EAGAIN,
    f"lease: a lease that is never given up propagates BlockingIOError ({type(persistent_error).__name__ if persistent_error else 'no error'})",
)
check(
    len(persistent_hits) >= 3 and persistent_elapsed >= 0.3,
    f"lease: the open was retried until the bound had passed ({len(persistent_hits)} opens in {persistent_elapsed:.2f} s)",
)
check(persistent_elapsed < 10, f"lease: the retry ends with the bound ({persistent_elapsed:.2f} s)")
check(
    f"stopped {persistent_skill}: " in persistent_output and "skipped " not in persistent_output,
    f"stopped line: an error while opening a source file names the skill (log: {persistent_output.strip()!r})",
)
check(not (fixture_root / "lease-persistent-repo").exists(), "lease: a skill whose file stays under a lease leaves no destination")
check(open_descriptor_count() == persistent_descriptors_before, "lease: the persistent case leaves no descriptor open")

# The bound has a margin. The kernel breaks a lease only once its clock has
# passed the break time, so the lease can break up to one clock tick after the
# bound a retry counted from its first failure (4 ms at 250 Hz, 10 ms at
# 100 Hz). A retry that gave up at the break time itself could give up just
# before the lease broke. The cases need no real lease and no real wait: the
# tool's time is a fake clock whose sleep advances it, and the open fails with
# BlockingIOError until a tick past the bound. The clock counts its sleeps
# instead of adding them up, so it does not drift.
class FakeClock:
    def __init__(self):
        self.sleeps = 0
        self.step = 0.0

    def monotonic(self):
        return 100.0 + self.sleeps * self.step

    def sleep(self, seconds):
        self.sleeps += 1
        self.step = seconds

    def elapsed(self):
        return self.sleeps * self.step


@contextmanager
def patched_tool_globals(**replacements):
    absent = object()
    saved = {name: tool_globals.get(name, absent) for name in replacements}
    tool_globals.update(replacements)
    try:
        yield
    finally:
        for name, value in saved.items():
            if value is absent:
                del tool_globals[name]
            else:
                tool_globals[name] = value


def leased_open(clock, name, release_after, first_failure):
    """os.open failing with BlockingIOError for `name` until release_after s past its first failure."""
    def fake_open(path, flags, mode=0o777, *, dir_fd=None):
        if dir_fd is not None and path == name:
            if not first_failure:
                first_failure.append(clock.monotonic())
            if release_after is None or clock.monotonic() < first_failure[0] + release_after:
                raise BlockingIOError(errno.EAGAIN, os.strerror(errno.EAGAIN), path)
        return real_open(path, flags, mode, dir_fd=dir_fd)

    return fake_open


margin_checkout = make_checkout("lease-margin-checkout")
margin_file = margin_checkout / "skills" / "ct" / "nested" / "data.txt"
margin_stat = margin_file.lstat()
margin_entry = tool_globals["SourceTreeEntry"](
    path=margin_file, mode=margin_stat.st_mode, device=margin_stat.st_dev, inode=margin_stat.st_ino
)
BREAK_SECONDS = 45.0
margin = tool_globals.get("LEASE_BREAK_MARGIN_SECONDS")
check(
    isinstance(margin, (int, float)) and margin >= 0.010,
    f"lease margin: the bound has a margin of at least one 100 Hz tick ({margin!r} s)",
)


def open_on_fake_clock(release_after):
    """Open the file with a lease that breaks release_after s after the first failed open (never, if None)."""
    clock = FakeClock()
    first_failure = []
    descriptors_before = open_descriptor_count()
    descriptor = None
    error = None
    os.open = leased_open(clock, "data.txt", release_after, first_failure)
    try:
        with patched_tool_globals(
            time=SimpleNamespace(monotonic=clock.monotonic, sleep=clock.sleep),
            lease_break_seconds=lambda: BREAK_SECONDS,
        ):
            with hang_guard(10):
                try:
                    descriptor = tool_globals["open_source_file"](margin_entry)
                except BaseException as exc:
                    error = exc
    finally:
        os.open = real_open
    if descriptor is not None:
        os.close(descriptor)
    return descriptor, error, clock, open_descriptor_count() == descriptors_before


for tick in (0.004, 0.010):
    margin_descriptor, margin_error, margin_clock, margin_closed = open_on_fake_clock(BREAK_SECONDS + tick)
    check(
        margin_descriptor is not None and margin_error is None,
        f"lease margin: a lease the kernel breaks {tick * 1000:.0f} ms after the break time is still waited out "
        f"({type(margin_error).__name__ if margin_error else 'opened'} at +{margin_clock.elapsed():.3f} s)",
    )
    check(margin_closed, f"lease margin: the {tick * 1000:.0f} ms case leaves no descriptor open")

# The bound is still finite: a lease that is never broken ends the retry one
# margin past the break time, on the fake clock and so at once.
never_descriptor, never_error, never_clock, never_closed = open_on_fake_clock(None)
check(
    never_descriptor is None
    and isinstance(never_error, BlockingIOError)
    and isinstance(margin, (int, float))
    and BREAK_SECONDS + margin - 1e-6 <= never_clock.elapsed() < BREAK_SECONDS + margin + 0.5,
    f"lease margin: a lease that is never broken ends the retry one margin past the break time "
    f"({type(never_error).__name__ if never_error else 'opened'} at +{never_clock.elapsed():.3f} s)",
)
check(never_closed, "lease margin: the never-broken case leaves no descriptor open")

# The bound is the kernel's lease-break time, and 45 seconds if it cannot be read.
real_lease_path = tool_globals.get("LEASE_BREAK_TIME_PATH")
lease_time_file = fixture_root / "lease-break-time"
if callable(real_lease_break_seconds):
    try:
        for text, expected in (("7\n", 7.0), ("0\n", 0.0), ("-3\n", 0.0), ("not a number\n", 45.0), ("", 45.0)):
            lease_time_file.write_text(text, encoding="utf-8")
            tool_globals["LEASE_BREAK_TIME_PATH"] = lease_time_file
            check(real_lease_break_seconds() == expected, f"lease: a lease-break time file holding {text!r} gives {expected} s")
        tool_globals["LEASE_BREAK_TIME_PATH"] = fixture_root / "no-such-lease-break-time"
        check(real_lease_break_seconds() == 45.0, "lease: a lease-break time file that cannot be read gives 45 s")
    finally:
        tool_globals["LEASE_BREAK_TIME_PATH"] = real_lease_path
    if real_lease_path is not None and real_lease_path.is_file():
        check(
            real_lease_break_seconds() == float(int(real_lease_path.read_text(encoding="ascii"))),
            "lease: the bound is the kernel's own lease-break time",
        )
else:
    check(False, "lease: the bound is a function of its own")

# A real lease, held by another process that gives it up a moment after the
# kernel tells it another process opened the file.
LEASE_HOLDER = """
import fcntl, os, signal, sys, time
descriptor = os.open(sys.argv[1], os.O_RDONLY)
def give_up(signum, frame):
    time.sleep(float(sys.argv[2]))
    fcntl.fcntl(descriptor, fcntl.F_SETLEASE, fcntl.F_UNLCK)
signal.signal(signal.SIGIO, give_up)
try:
    fcntl.fcntl(descriptor, fcntl.F_SETLEASE, fcntl.F_WRLCK)
except OSError as exc:
    print("unsupported: " + str(exc), flush=True)
    sys.exit(0)
print("ready", flush=True)
signal.pause()
"""
real_lease_checkout = make_checkout("lease-real-checkout")
real_lease_home = linked_home("lease-real-home", real_lease_checkout)
real_lease_destination = fixture_root / "lease-real-repo" / ".agents" / "skills" / "ct"
real_lease_file = real_lease_checkout / "skills" / "ct" / "nested" / "data.txt"
lease_holder = subprocess.Popen(
    [sys.executable, "-I", "-c", LEASE_HOLDER, str(real_lease_file), "0.5"],
    stdout=subprocess.PIPE,
    text=True,
)
try:
    with hang_guard(30):
        holder_state = lease_holder.stdout.readline().strip()
        if holder_state != "ready":
            print(f"SKIP: this filesystem or kernel gives no lease on a file ({holder_state})")
        else:
            real_lease_started = time.monotonic()
            real_lease_error, real_lease_output = run_and_capture(
                lambda: link_or_copy_skill(
                    real_lease_home / ".agents" / "skills" / "ct", real_lease_destination, False, False
                )
            )
            real_lease_elapsed = time.monotonic() - real_lease_started
            check(
                real_lease_error is None
                and (real_lease_destination / "nested" / "data.txt").read_bytes() == b"data\n",
                f"lease: a file under a real lease is copied once the holder gives it up ({type(real_lease_error).__name__ if real_lease_error else 'no error'}: {real_lease_error})",
            )
            check(real_lease_elapsed >= 0.4, f"lease: the open waited for the holder ({real_lease_elapsed:.2f} s)")
            check("skipped " not in real_lease_output and "stopped " not in real_lease_output, "lease: waiting for a lease logs neither a skip nor a stop")
finally:
    lease_holder.terminate()
    lease_holder.wait(timeout=10)
    lease_holder.stdout.close()

# A source file larger than one read chunk is copied byte for byte.
big_checkout = make_checkout("big-checkout")
big_data = bytes(range(256)) * (3 * 4096 + 1)
(big_checkout / "skills" / "ct" / "big.bin").write_bytes(big_data)
big_home = linked_home("big-home", big_checkout)
big_destination = fixture_root / "big-repo" / ".agents" / "skills" / "ct"
try:
    with redirect_stdout(io.StringIO()):
        link_or_copy_skill(big_home / ".agents" / "skills" / "ct", big_destination, False, False)
except BaseException as exc:
    check(False, f"skip-only-links: a multi-megabyte source file is copied ({type(exc).__name__}: {exc})")
else:
    check((big_destination / "big.bin").read_bytes() == big_data, "skip-only-links: a multi-megabyte source file is copied byte for byte through the non-blocking descriptor")

raise SystemExit(1 if failures else 0)
PY
then
    pass 'a skill source under a symlinked ancestor is read, every destination and in-skill symlink check still holds, a race is a logged skip, and any other error stops the run'
else
    fail 'a skill source under a symlinked ancestor is read, every destination and in-skill symlink check still holds, a race is a logged skip, and any other error stops the run'
fi

printf '%s\n' 'Given: a skill with more files than the descriptor limit lets one run hold open'
# A non-race error stops the run. Too many open files is one a test can cause
# for any uid: the copy opens every file of a skill before it writes, so a
# skill larger than the limit raises EMFILE. The old catch-all logged that as a
# skip and exited 0 with the skill missing.
OPEN_LIMIT_HOME="$TMPDIR_ROOT/open-limit-home"
OPEN_LIMIT_REPO="$TMPDIR_ROOT/open-limit-repo"
mkdir -p "$OPEN_LIMIT_HOME/.agents/skills/ct" "$OPEN_LIMIT_REPO"
for open_limit_index in $(seq 1 100); do
    printf '%s\n' "file $open_limit_index" > "$OPEN_LIMIT_HOME/.agents/skills/ct/file-$open_limit_index.txt"
done
git init -q "$OPEN_LIMIT_REPO"

printf '%s\n' 'When: bootstrap copies it under a limit of 64 open files'
if (
    ulimit -n 64
    env -u AGENT_PROTOCOL_ROOT \
        HOME="$OPEN_LIMIT_HOME" \
        OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
        python3 "$SETUP_SCRIPT" \
            --repo "$OPEN_LIMIT_REPO" \
            "${LINKED_AGENTS_FLAGS[@]}"
) > "$TMPDIR_ROOT/open-limit.log" 2>&1; then
    fail 'bootstrap exits non-zero when a skill cannot be opened because the descriptor limit is reached'
else
    pass 'bootstrap exits non-zero when a skill cannot be opened because the descriptor limit is reached'
fi

printf '%s\n' 'Then: the failure is named, is not logged as a skip, and leaves no skill behind'
assert_contains "$TMPDIR_ROOT/open-limit.log" 'Too many open files' 'the descriptor-limit failure is reported'
assert_not_contains "$TMPDIR_ROOT/open-limit.log" 'skipped ' 'the descriptor-limit failure is not logged as a skip'
assert_not_exists "$OPEN_LIMIT_REPO/.agents/skills/ct" 'a skill that could not be opened leaves no destination'

printf '%s\n' 'Given: a skill with a folder inside it that cannot be read, beside a skill that can be copied'
# The listing used to pass over a folder it could not read, so the skill was
# copied without that folder's files and the run exited 0. The listing now
# stops at it, and preflight uses the same listing, so the run stops before it
# writes anything, for the skill that could be copied as well. A mode-000 folder
# is still readable by root, so the case does not run as root.
if [[ "$(id -u)" -eq 0 ]]; then
    printf '%s\n' 'SKIP: a mode-000 folder is still readable by root'
else
    UNREADABLE_HOME="$TMPDIR_ROOT/unreadable-folder-home"
    UNREADABLE_REPO="$TMPDIR_ROOT/unreadable-folder-repo"
    UNREADABLE_FOLDER="$UNREADABLE_HOME/.agents/skills/ct/private"
    mkdir -p "$UNREADABLE_HOME/.agents/skills/speckit-analyze" "$UNREADABLE_FOLDER" "$UNREADABLE_REPO"
    printf '%s\n' 'a skill that can be copied' > "$UNREADABLE_HOME/.agents/skills/speckit-analyze/SKILL.md"
    printf '%s\n' 'a skill with a folder that cannot be read' > "$UNREADABLE_HOME/.agents/skills/ct/SKILL.md"
    printf '%s\n' 'inside the folder that cannot be read' > "$UNREADABLE_FOLDER/data.txt"
    chmod 000 "$UNREADABLE_FOLDER"
    git init -q "$UNREADABLE_REPO"
    UNREADABLE_TREE_BEFORE="$(find "$UNREADABLE_REPO" -path "$UNREADABLE_REPO/.git" -prune -o -print | sort)"

    printf '%s\n' 'When: bootstrap copies skills and one skill has a folder that cannot be read'
    UNREADABLE_STATUS=0
    env -u AGENT_PROTOCOL_ROOT \
        HOME="$UNREADABLE_HOME" \
        OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
        python3 "$SETUP_SCRIPT" \
            --repo "$UNREADABLE_REPO" \
            "${LINKED_AGENTS_FLAGS[@]}" > "$TMPDIR_ROOT/unreadable-folder.log" 2>&1 || UNREADABLE_STATUS=$?
    chmod 755 "$UNREADABLE_FOLDER"

    printf '%s\n' 'Then: the run stops before any write, and the error names the folder'
    if [[ "$UNREADABLE_STATUS" -ne 0 ]]; then
        pass 'bootstrap exits non-zero when a skill has a folder that cannot be read'
    else
        fail 'bootstrap exits non-zero when a skill has a folder that cannot be read'
    fi
    assert_contains "$TMPDIR_ROOT/unreadable-folder.log" "Permission denied: '$UNREADABLE_FOLDER'" 'the error names the folder that cannot be read'
    assert_not_contains "$TMPDIR_ROOT/unreadable-folder.log" 'copied ' 'a run stopped by a folder that cannot be read copies nothing'
    assert_not_exists "$UNREADABLE_REPO/.agents/skills/speckit-analyze" 'the skill that could be copied is not copied either'
    assert_not_exists "$UNREADABLE_REPO/.agents/skills/ct" 'a skill with a folder that cannot be read leaves no destination'
    assert_equal \
        "$(find "$UNREADABLE_REPO" -path "$UNREADABLE_REPO/.git" -prune -o -print | sort)" \
        "$UNREADABLE_TREE_BEFORE" \
        'a run stopped by a folder that cannot be read writes nothing to the repository'
fi

printf '%s\n' 'Given: a command template folder with a folder inside it that cannot be read'
# The stop is in the listing every source tree goes through, so it is not only
# for skills: the command templates, the worktree and overlay templates, the
# target repository's .specify and staged outputs are listed by it too. The
# command template root stands for them here. A mode-000 folder is still
# readable by root, so the case does not run as root.
if [[ "$(id -u)" -eq 0 ]]; then
    printf '%s\n' 'SKIP: a mode-000 folder is still readable by root'
else
    UNREADABLE_COMMAND_ROOT="$TMPDIR_ROOT/unreadable-command-root"
    UNREADABLE_COMMAND_HOME="$TMPDIR_ROOT/unreadable-command-home"
    UNREADABLE_COMMAND_REPO="$TMPDIR_ROOT/unreadable-command-repo"
    UNREADABLE_COMMAND_FOLDER="$UNREADABLE_COMMAND_ROOT/private"
    mkdir -p "$UNREADABLE_COMMAND_FOLDER" "$UNREADABLE_COMMAND_HOME" "$UNREADABLE_COMMAND_REPO"
    printf '%s\n' 'a command that can be copied' > "$UNREADABLE_COMMAND_ROOT/00-safe.md"
    printf '%s\n' 'inside the folder that cannot be read' > "$UNREADABLE_COMMAND_FOLDER/hidden.md"
    chmod 000 "$UNREADABLE_COMMAND_FOLDER"
    git init -q "$UNREADABLE_COMMAND_REPO"
    UNREADABLE_COMMAND_TREE_BEFORE="$(find "$UNREADABLE_COMMAND_REPO" "$UNREADABLE_COMMAND_HOME" -path "$UNREADABLE_COMMAND_REPO/.git" -prune -o -print | sort)"

    printf '%s\n' 'When: bootstrap copies command templates and one folder of them cannot be read'
    UNREADABLE_COMMAND_STATUS=0
    env -u AGENT_PROTOCOL_ROOT \
        HOME="$UNREADABLE_COMMAND_HOME" \
        OPSX_COMMAND_TEMPLATE_ROOT="$UNREADABLE_COMMAND_ROOT" \
        python3 "$SETUP_SCRIPT" \
            --repo "$UNREADABLE_COMMAND_REPO" \
            --no-skill-links \
            "${LINKED_AGENTS_FLAGS[@]}" > "$TMPDIR_ROOT/unreadable-command.log" 2>&1 || UNREADABLE_COMMAND_STATUS=$?
    chmod 755 "$UNREADABLE_COMMAND_FOLDER"

    printf '%s\n' 'Then: the run exits 1 before any write, and the error names the folder'
    assert_equal "$UNREADABLE_COMMAND_STATUS" 1 'bootstrap exits 1 when a command template folder cannot be read'
    assert_contains "$TMPDIR_ROOT/unreadable-command.log" "Permission denied: '$UNREADABLE_COMMAND_FOLDER'" 'the error names the command template folder that cannot be read'
    assert_not_contains "$TMPDIR_ROOT/unreadable-command.log" 'copied ' 'a run stopped by a command template folder that cannot be read copies nothing'
    assert_equal \
        "$(find "$UNREADABLE_COMMAND_REPO" "$UNREADABLE_COMMAND_HOME" -path "$UNREADABLE_COMMAND_REPO/.git" -prune -o -print | sort)" \
        "$UNREADABLE_COMMAND_TREE_BEFORE" \
        'a run stopped by a command template folder that cannot be read writes nothing'
fi

printf '%s\n' 'Given: a skill with a file that cannot be read'
# A stopped run names the skill: the last log line used to name another skill,
# and the traceback names only the file's base name.
if [[ "$(id -u)" -eq 0 ]]; then
    printf '%s\n' 'SKIP: a mode-000 file is still readable by root'
else
    STOPPED_HOME="$TMPDIR_ROOT/stopped-skill-home"
    STOPPED_REPO="$TMPDIR_ROOT/stopped-skill-repo"
    mkdir -p "$STOPPED_HOME/.agents/skills/ct" "$STOPPED_REPO"
    printf '%s\n' 'a skill with a file that cannot be read' > "$STOPPED_HOME/.agents/skills/ct/SKILL.md"
    printf '%s\n' 'a file that cannot be read' > "$STOPPED_HOME/.agents/skills/ct/secret.txt"
    chmod 000 "$STOPPED_HOME/.agents/skills/ct/secret.txt"
    git init -q "$STOPPED_REPO"

    printf '%s\n' 'When: bootstrap copies skills and one skill file cannot be read'
    STOPPED_STATUS=0
    env -u AGENT_PROTOCOL_ROOT \
        HOME="$STOPPED_HOME" \
        OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
        python3 "$SETUP_SCRIPT" \
            --repo "$STOPPED_REPO" \
            "${LINKED_AGENTS_FLAGS[@]}" > "$TMPDIR_ROOT/stopped-skill.log" 2>&1 || STOPPED_STATUS=$?
    chmod 644 "$STOPPED_HOME/.agents/skills/ct/secret.txt"

    printf '%s\n' 'Then: the run exits 1 and a stopped line names the skill'
    assert_equal "$STOPPED_STATUS" 1 'bootstrap exits 1 when a skill file cannot be read'
    assert_contains "$TMPDIR_ROOT/stopped-skill.log" "stopped $STOPPED_HOME/.agents/skills/ct: " 'a stopped run logs a line naming the skill path'
    assert_contains "$TMPDIR_ROOT/stopped-skill.log" 'Permission denied' 'the stopped line carries the error'
    assert_not_contains "$TMPDIR_ROOT/stopped-skill.log" 'skipped ' 'a file that cannot be read is not logged as a skip'
    assert_not_exists "$STOPPED_REPO/.agents/skills/ct" 'a skill whose file cannot be read leaves no destination'
fi

printf '%s\n' 'Given: overlay template trees with and without the shape compatibility marker'
make_fake_overlay_template() {
    local root="$1"
    local marking="$2"
    mkdir -p \
        "$root/specify/extensions/git/commands" \
        "$root/specify/extensions/git/scripts/bash" \
        "$root/specify/extensions/git/scripts/powershell" \
        "$root/specify/shell"
    printf '%s\n' 'name: git' > "$root/specify/extensions/git/extension.yml"
    printf '%s\n' 'fixture config template' > "$root/specify/extensions/git/config-template.yml"
    for overlay_command in commit feature initialize park remote resume validate; do
        printf '%s\n' "# speckit.git.$overlay_command fixture" \
            > "$root/specify/extensions/git/commands/speckit.git.$overlay_command.md"
    done
    for overlay_script in auto-commit create-new-feature get-last-worktree git-common initialize-repo park resume workspace-common; do
        {
            printf '%s\n' '#!/usr/bin/env bash'
            printf '%s\n' 'set -euo pipefail'
            if [[ "$marking" == 'marked' ]]; then
                printf '%s\n' '# speckit-overlay-shape: 1'
            fi
            printf '%s\n' "# fixture overlay $overlay_script"
            if [[ "$overlay_script" == 'git-common' ]]; then
                printf '%s\n' 'load_git_worktrees() {' '    :' '}'
            fi
        } > "$root/specify/extensions/git/scripts/bash/$overlay_script.sh"
    done
    for overlay_script in auto-commit create-new-feature git-common initialize-repo; do
        printf '%s\n' "# fixture overlay $overlay_script" \
            > "$root/specify/extensions/git/scripts/powershell/$overlay_script.ps1"
    done
    printf '%s\n' 'fixture shell helper' > "$root/specify/shell/select-worktree.sh"
    for template_agent_dir in agents claude codex; do
        for overlay_skill in speckit-specify speckit-git-feature speckit-git-validate; do
            mkdir -p "$root/$template_agent_dir/skills/$overlay_skill"
            printf '%s\n' "fixture overlay skill $template_agent_dir/$overlay_skill" \
                > "$root/$template_agent_dir/skills/$overlay_skill/SKILL.md"
        done
    done
}

customize_installed_overlay() {
    local repo="$1"
    printf '%s\n' '# repository-specific overlay customization' \
        >> "$repo/.specify/extensions/git/scripts/bash/git-common.sh"
    printf '%s\n' 'repository-specific shell customization' \
        > "$repo/.specify/shell/select-worktree.sh"
    printf '%s\n' 'repository-specific overlay skill customization' \
        > "$repo/.claude/skills/speckit-specify/SKILL.md"
}

# Stamps the installed overlay's content marker (scripts/bash/.speckit-overlay-content)
# with the digest $template would currently produce, by calling the same
# worktree_git_overlay_content_digest/write_overlay_content_marker functions
# setup-openspeckit itself uses -- so a fixture can represent "this repo was
# already fully synced to $template" without duplicating the hashing logic.
stamp_overlay_content_marker() {
    local repo="$1"
    local template="$2"
    if ! python3 - "$SETUP_SCRIPT" "$template" "$repo" <<'PY'
from pathlib import Path
import runpy
import sys

namespace = runpy.run_path(sys.argv[1], run_name="setup_openspeckit_test")
digest_fn = namespace["worktree_git_overlay_content_digest"]
write_marker = namespace["write_overlay_content_marker"]
template_git_root = Path(sys.argv[2]) / "specify" / "extensions" / "git"
repo_git_root = Path(sys.argv[3]) / ".specify" / "extensions" / "git"
digest = digest_fn(template_git_root)
if digest is None:
    raise SystemExit(f"template digest unavailable under {template_git_root}")
write_marker(repo_git_root, digest, False)
PY
    then
        printf 'FAIL: could not stamp overlay content marker fixture for %s\n' "$repo" >&2
        exit 1
    fi
}

MARKED_TEMPLATE_ROOT="$TMPDIR_ROOT/marked-overlay-templates"
UNMARKED_TEMPLATE_ROOT="$TMPDIR_ROOT/unmarked-overlay-templates"
make_fake_overlay_template "$MARKED_TEMPLATE_ROOT" marked
make_fake_overlay_template "$UNMARKED_TEMPLATE_ROOT" unmarked

OVERLAY_REFRESH_FLAGS=(
    --skip-init
    --no-speckit-registration
    --no-repo-agent-pointers
    --no-skill-links
    --no-skill-shape-blocks
    --no-global-agent-pointers
    --preserve-readmes
)

install_overlay_fixture() {
    local repo="$1"
    local template="$2"
    mkdir -p "$repo/.specify" "$repo/.claude/skills" "$repo/.agents/skills" "$repo/.codex/skills"
    cp -a "$template/specify/extensions" "$repo/.specify/extensions"
    cp -a "$template/specify/shell" "$repo/.specify/shell"
    for repo_agent_mapping in '.agents:agents' '.claude:claude' '.codex:codex'; do
        local repo_agent_dir="${repo_agent_mapping%%:*}"
        local template_agent_dir="${repo_agent_mapping##*:}"
        cp -a "$template/$template_agent_dir/skills/." "$repo/$repo_agent_dir/skills/"
    done
    git init -q -b main "$repo"
}

printf '%s\n' 'When: a marked template meets an installed overlay without the marker'
STALE_OVERLAY_REPO="$TMPDIR_ROOT/stale-overlay-repo"
STALE_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/stale-overlay-protocol"
install_overlay_fixture "$STALE_OVERLAY_REPO" "$UNMARKED_TEMPLATE_ROOT"
customize_installed_overlay "$STALE_OVERLAY_REPO"
export AGENT_PROTOCOL_ROOT="$STALE_OVERLAY_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$MARKED_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$STALE_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/stale-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: stale-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/stale-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: the git extension, the shell tree, and the three skill trees are replaced'
assert_contains "$TMPDIR_ROOT/stale-overlay.log" 'replacing incompatible Spec Kit git extension' 'unmarked overlay is reported as incompatible'
assert_contains "$STALE_OVERLAY_REPO/.specify/extensions/git/scripts/bash/git-common.sh" '# speckit-overlay-shape: 1' 'unmarked overlay refresh installs the marked helper'
assert_not_contains "$STALE_OVERLAY_REPO/.specify/extensions/git/scripts/bash/git-common.sh" 'repository-specific overlay customization' 'unmarked overlay refresh replaces the git extension tree'
assert_not_contains "$STALE_OVERLAY_REPO/.specify/shell/select-worktree.sh" 'repository-specific shell customization' 'unmarked overlay refresh replaces the shell tree'
assert_not_contains "$STALE_OVERLAY_REPO/.claude/skills/speckit-specify/SKILL.md" 'repository-specific overlay skill customization' 'unmarked overlay refresh replaces the overlay skill trees'
assert_contains "$STALE_OVERLAY_REPO/.codex/skills/speckit-git-validate/SKILL.md" 'fixture overlay skill codex/speckit-git-validate' 'unmarked overlay refresh restores every overlay skill home'

printf '%s\n' 'Given: an old-style overlay whose Agents skill destination is a symlink outside the repo'
LINKED_OVERLAY_REPO="$TMPDIR_ROOT/linked-overlay-repo"
LINKED_OVERLAY_HOME="$TMPDIR_ROOT/linked-overlay-home"
LINKED_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/linked-overlay-protocol"
LINKED_OVERLAY_EXTERNAL="$TMPDIR_ROOT/linked-overlay-external"
LINKED_OVERLAY_DESTINATION="$LINKED_OVERLAY_REPO/.agents/skills/speckit-git-validate"
LINKED_OVERLAY_EXTERNAL_BEFORE="$TMPDIR_ROOT/linked-overlay-external.before"
LINKED_OVERLAY_EXTERNAL_AFTER="$TMPDIR_ROOT/linked-overlay-external.after"
LINKED_OVERLAY_EXTERNAL_MODES_BEFORE="$TMPDIR_ROOT/linked-overlay-external-modes.before"
LINKED_OVERLAY_EXTERNAL_MODES_AFTER="$TMPDIR_ROOT/linked-overlay-external-modes.after"
install_overlay_fixture "$LINKED_OVERLAY_REPO" "$UNMARKED_TEMPLATE_ROOT"
mkdir -p "$LINKED_OVERLAY_HOME" "$LINKED_OVERLAY_EXTERNAL/nested"
printf '%s\n' 'external validator skill' > "$LINKED_OVERLAY_EXTERNAL/SKILL.md"
printf '%s\n' 'external validator helper' > "$LINKED_OVERLAY_EXTERNAL/nested/helper.txt"
chmod 0700 "$LINKED_OVERLAY_EXTERNAL"
chmod 0710 "$LINKED_OVERLAY_EXTERNAL/nested"
chmod 0640 "$LINKED_OVERLAY_EXTERNAL/SKILL.md"
chmod 0600 "$LINKED_OVERLAY_EXTERNAL/nested/helper.txt"
rm -rf "$LINKED_OVERLAY_DESTINATION"
ln -s "$LINKED_OVERLAY_EXTERNAL" "$LINKED_OVERLAY_DESTINATION"
snapshot_repo "$LINKED_OVERLAY_EXTERNAL" > "$LINKED_OVERLAY_EXTERNAL_BEFORE"
snapshot_repo_modes "$LINKED_OVERLAY_EXTERNAL" > "$LINKED_OVERLAY_EXTERNAL_MODES_BEFORE"

LINKED_OVERLAY_FLAGS=(
    --skip-init
    --no-speckit-registration
    --no-repo-agent-pointers
    --no-skill-links
    --no-global-agent-pointers
    --preserve-readmes
)

printf '%s\n' 'When: the bootstrap plans that refresh with --dry-run'
export HOME="$LINKED_OVERLAY_HOME"
export AGENT_PROTOCOL_ROOT="$LINKED_OVERLAY_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$MARKED_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$LINKED_OVERLAY_REPO" --dry-run "${LINKED_OVERLAY_FLAGS[@]}" \
    > "$TMPDIR_ROOT/linked-overlay-dry-run.log" 2>&1; then
    printf '%s\n' 'FAIL: linked-overlay dry-run bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/linked-overlay-dry-run.log"
    exit 1
fi

printf '%s\n' 'Then: the dry run plans the replacement without touching the link'
assert_contains "$TMPDIR_ROOT/linked-overlay-dry-run.log" "would replace skill link $LINKED_OVERLAY_DESTINATION with worktree overlay" 'dry run plans the skill link replacement'
if [[ -L "$LINKED_OVERLAY_DESTINATION" ]]; then
    pass 'dry run leaves the symlinked overlay skill destination in place'
else
    fail 'dry run changes the symlinked overlay skill destination'
fi

printf '%s\n' 'When: the bootstrap refreshes that old-style overlay for real'
if ! python3 "$SETUP_SCRIPT" --repo "$LINKED_OVERLAY_REPO" "${LINKED_OVERLAY_FLAGS[@]}" \
    > "$TMPDIR_ROOT/linked-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: linked-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/linked-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: the link is replaced by a real overlay directory and the target is untouched'
snapshot_repo "$LINKED_OVERLAY_EXTERNAL" > "$LINKED_OVERLAY_EXTERNAL_AFTER"
snapshot_repo_modes "$LINKED_OVERLAY_EXTERNAL" > "$LINKED_OVERLAY_EXTERNAL_MODES_AFTER"
assert_contains "$TMPDIR_ROOT/linked-overlay.log" "replaced skill link $LINKED_OVERLAY_DESTINATION with worktree overlay" 'skill link replacement is logged'
assert_regular_directory "$LINKED_OVERLAY_DESTINATION" 'replaced skill link becomes a regular directory'
assert_file "$LINKED_OVERLAY_DESTINATION/SKILL.md" 'replaced skill link holds the overlay skill document'
assert_contains "$LINKED_OVERLAY_DESTINATION/SKILL.md" 'fixture overlay skill agents/speckit-git-validate' 'replaced skill link holds the checked-in overlay content'
assert_not_contains "$LINKED_OVERLAY_DESTINATION/SKILL.md" 'external validator skill' 'replaced skill link does not copy the link target'
assert_contains "$LINKED_OVERLAY_EXTERNAL/SKILL.md" 'external validator skill' 'skill link target keeps its own content'
if cmp -s "$LINKED_OVERLAY_EXTERNAL_BEFORE" "$LINKED_OVERLAY_EXTERNAL_AFTER"; then
    pass 'skill link replacement preserves external file paths and hashes'
else
    fail 'skill link replacement changes external file paths or hashes'
fi
if cmp -s "$LINKED_OVERLAY_EXTERNAL_MODES_BEFORE" "$LINKED_OVERLAY_EXTERNAL_MODES_AFTER"; then
    pass 'skill link replacement preserves external path types and modes'
else
    fail 'skill link replacement changes external path types or modes'
fi
assert_contains "$TMPDIR_ROOT/linked-overlay.log" 'done' 'skill link replacement run reaches the end of the bootstrap'
assert_contains "$LINKED_OVERLAY_DESTINATION/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'replaced skill link receives the managed shape block'
assert_contains "$LINKED_OVERLAY_REPO/.claude/skills/speckit-specify/SKILL.md" '<!-- OPENSPEC-SPECKIT-SHAPE:START -->' 'skill link replacement run still writes the other shape blocks'

printf '%s\n' 'When: a marked template meets an installed overlay that already carries the marker and a current content digest'
MARKED_OVERLAY_REPO="$TMPDIR_ROOT/marked-overlay-repo"
MARKED_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/marked-overlay-protocol"
install_overlay_fixture "$MARKED_OVERLAY_REPO" "$MARKED_TEMPLATE_ROOT"
stamp_overlay_content_marker "$MARKED_OVERLAY_REPO" "$MARKED_TEMPLATE_ROOT"
MARKED_OVERLAY_CONTENT_MARKER="$MARKED_OVERLAY_REPO/.specify/extensions/git/scripts/bash/.speckit-overlay-content"
cp "$MARKED_OVERLAY_CONTENT_MARKER" "$TMPDIR_ROOT/marked-overlay-content-marker.before"
customize_installed_overlay "$MARKED_OVERLAY_REPO"
export AGENT_PROTOCOL_ROOT="$MARKED_OVERLAY_PROTOCOL_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$MARKED_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/marked-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: marked-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/marked-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: an overlay whose shape and content are both current keeps its customizations, unrefreshed'
assert_not_contains "$TMPDIR_ROOT/marked-overlay.log" 'replacing incompatible Spec Kit git extension' 'marked overlay is treated as compatible'
assert_not_contains "$TMPDIR_ROOT/marked-overlay.log" 'refreshing Spec Kit git extension scripts' 'marked overlay with a current content digest is not treated as stale'
assert_contains "$MARKED_OVERLAY_REPO/.specify/extensions/git/scripts/bash/git-common.sh" 'repository-specific overlay customization' 'marked overlay keeps its git extension customization'
assert_contains "$MARKED_OVERLAY_REPO/.specify/shell/select-worktree.sh" 'repository-specific shell customization' 'marked overlay keeps its shell customization'
assert_contains "$MARKED_OVERLAY_REPO/.claude/skills/speckit-specify/SKILL.md" 'repository-specific overlay skill customization' 'marked overlay keeps its skill customization'
if cmp -s "$TMPDIR_ROOT/marked-overlay-content-marker.before" "$MARKED_OVERLAY_CONTENT_MARKER"; then
    pass 'marked overlay with a current content digest keeps its content marker unchanged'
else
    fail 'marked overlay with a current content digest rewrote its content marker'
fi

printf '%s\n' 'Given: a marked overlay template whose git-common.sh received a script-level bugfix'
CONTENT_CURRENT_TEMPLATE_ROOT="$TMPDIR_ROOT/content-current-overlay-templates"
CONTENT_STALE_TEMPLATE_ROOT="$TMPDIR_ROOT/content-stale-overlay-templates"
make_fake_overlay_template "$CONTENT_CURRENT_TEMPLATE_ROOT" marked
make_fake_overlay_template "$CONTENT_STALE_TEMPLATE_ROOT" marked
cat > "$CONTENT_CURRENT_TEMPLATE_ROOT/specify/extensions/git/scripts/bash/git-common.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# speckit-overlay-shape: 1
# fixture overlay git-common
load_git_worktrees() {
    : # post-bugfix body -- opensoft/workBenches#94
}
EOF
cat > "$CONTENT_STALE_TEMPLATE_ROOT/specify/extensions/git/scripts/bash/git-common.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# speckit-overlay-shape: 1
# fixture overlay git-common
load_git_worktrees() {
    : # pre-bugfix body -- opensoft/workBenches#94
}
EOF

printf '%s\n' 'When: an overlay installed from the old template meets a rerun against the bugfixed template'
CONTENT_STALE_OVERLAY_REPO="$TMPDIR_ROOT/content-stale-overlay-repo"
CONTENT_STALE_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/content-stale-overlay-protocol"
install_overlay_fixture "$CONTENT_STALE_OVERLAY_REPO" "$CONTENT_STALE_TEMPLATE_ROOT"
stamp_overlay_content_marker "$CONTENT_STALE_OVERLAY_REPO" "$CONTENT_STALE_TEMPLATE_ROOT"
customize_installed_overlay "$CONTENT_STALE_OVERLAY_REPO"
export AGENT_PROTOCOL_ROOT="$CONTENT_STALE_OVERLAY_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$CONTENT_CURRENT_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$CONTENT_STALE_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/content-stale-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: content-stale-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/content-stale-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: the shape marker alone could not have caught this, but the content digest does, and the rerun refreshes it once'
assert_not_contains "$TMPDIR_ROOT/content-stale-overlay.log" 'replacing incompatible Spec Kit git extension' 'stale content is not reported as a shape incompatibility'
assert_contains "$TMPDIR_ROOT/content-stale-overlay.log" 'refreshing Spec Kit git extension scripts' 'stale content is reported by name'
assert_contains "$TMPDIR_ROOT/content-stale-overlay.log" 'installed content digest is stale against the current template' 'stale content refresh names why it happened'
CONTENT_STALE_GIT_COMMON="$CONTENT_STALE_OVERLAY_REPO/.specify/extensions/git/scripts/bash/git-common.sh"
assert_contains "$CONTENT_STALE_GIT_COMMON" 'post-bugfix body' 'content-stale refresh installs the bugfixed script body'
assert_not_contains "$CONTENT_STALE_GIT_COMMON" 'pre-bugfix body' 'content-stale refresh removes the pre-bugfix script body'
assert_not_contains "$CONTENT_STALE_GIT_COMMON" 'repository-specific overlay customization' 'content-stale refresh replaces the git extension tree'
assert_contains "$CONTENT_STALE_OVERLAY_REPO/.specify/shell/select-worktree.sh" 'repository-specific shell customization' 'a content-only refresh leaves the unrelated shell tree alone'
assert_contains "$CONTENT_STALE_OVERLAY_REPO/.claude/skills/speckit-specify/SKILL.md" 'repository-specific overlay skill customization' 'a content-only refresh leaves the unrelated skill overlays alone'

printf '%s\n' 'When: the same repository reruns again with nothing left to refresh'
if ! python3 "$SETUP_SCRIPT" --repo "$CONTENT_STALE_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/content-stale-overlay-second.log" 2>&1; then
    printf '%s\n' 'FAIL: second content-stale-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/content-stale-overlay-second.log"
    exit 1
fi
assert_not_contains "$TMPDIR_ROOT/content-stale-overlay-second.log" 'refreshing Spec Kit git extension scripts' 'the written content marker makes the next rerun a no-op'
assert_not_contains "$TMPDIR_ROOT/content-stale-overlay-second.log" 'replacing incompatible Spec Kit git extension' 'the written content marker also satisfies the shape check on rerun'

printf '%s\n' 'Given: a marked overlay installed before this content marker ever existed'
NO_CONTENT_MARKER_OVERLAY_REPO="$TMPDIR_ROOT/no-content-marker-overlay-repo"
NO_CONTENT_MARKER_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/no-content-marker-overlay-protocol"
install_overlay_fixture "$NO_CONTENT_MARKER_OVERLAY_REPO" "$CONTENT_CURRENT_TEMPLATE_ROOT"
customize_installed_overlay "$NO_CONTENT_MARKER_OVERLAY_REPO"
NO_CONTENT_MARKER_FILE="$NO_CONTENT_MARKER_OVERLAY_REPO/.specify/extensions/git/scripts/bash/.speckit-overlay-content"
assert_not_exists "$NO_CONTENT_MARKER_FILE" 'fixture predates the content marker entirely'

printf '%s\n' 'When: bootstrap first reruns against it'
export AGENT_PROTOCOL_ROOT="$NO_CONTENT_MARKER_OVERLAY_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$CONTENT_CURRENT_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$NO_CONTENT_MARKER_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/no-content-marker-first.log" 2>&1; then
    printf '%s\n' 'FAIL: first no-content-marker bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/no-content-marker-first.log"
    exit 1
fi

printf '%s\n' 'Then: the absent marker is treated as stale and refreshed exactly once, and the marker is written'
assert_contains "$TMPDIR_ROOT/no-content-marker-first.log" 'refreshing Spec Kit git extension scripts' 'an absent content marker is refreshed by name'
assert_not_contains "$NO_CONTENT_MARKER_OVERLAY_REPO/.specify/extensions/git/scripts/bash/git-common.sh" 'repository-specific overlay customization' 'the first rerun after adopting the content marker replaces the git extension tree'
assert_contains "$NO_CONTENT_MARKER_OVERLAY_REPO/.specify/shell/select-worktree.sh" 'repository-specific shell customization' 'the first rerun after adopting the content marker leaves the unrelated shell tree alone'
assert_contains "$NO_CONTENT_MARKER_OVERLAY_REPO/.claude/skills/speckit-specify/SKILL.md" 'repository-specific overlay skill customization' 'the first rerun after adopting the content marker leaves the unrelated skill overlays alone'
assert_file "$NO_CONTENT_MARKER_FILE" 'the first rerun writes the content marker'
assert_contains "$NO_CONTENT_MARKER_FILE" '# speckit-overlay-content: ' 'the written content marker uses the documented prefix'

printf '%s\n' 'When: bootstrap reruns again with the marker now in place'
if ! python3 "$SETUP_SCRIPT" --repo "$NO_CONTENT_MARKER_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/no-content-marker-second.log" 2>&1; then
    printf '%s\n' 'FAIL: second no-content-marker bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/no-content-marker-second.log"
    exit 1
fi
assert_not_contains "$TMPDIR_ROOT/no-content-marker-second.log" 'refreshing Spec Kit git extension scripts' 'the second rerun is idempotent once the marker is written'
assert_not_contains "$TMPDIR_ROOT/no-content-marker-second.log" 'replacing incompatible Spec Kit git extension' 'the second rerun does not treat the now-marked overlay as shape-incompatible either'

printf '%s\n' 'Given: a shape-compatible overlay whose reserved content-marker path is a directory, not a file'
NON_REGULAR_MARKER_REPO="$TMPDIR_ROOT/non-regular-marker-repo"
NON_REGULAR_MARKER_PROTOCOL_ROOT="$TMPDIR_ROOT/non-regular-marker-protocol"
install_overlay_fixture "$NON_REGULAR_MARKER_REPO" "$CONTENT_CURRENT_TEMPLATE_ROOT"
customize_installed_overlay "$NON_REGULAR_MARKER_REPO"
NON_REGULAR_MARKER_PATH="$NON_REGULAR_MARKER_REPO/.specify/extensions/git/scripts/bash/.speckit-overlay-content"
mkdir -p "$NON_REGULAR_MARKER_PATH"
printf '%s\n' 'do not delete me' > "$NON_REGULAR_MARKER_PATH/sentinel.txt"
NON_REGULAR_GIT_COMMON="$NON_REGULAR_MARKER_REPO/.specify/extensions/git/scripts/bash/git-common.sh"

printf '%s\n' 'When: bootstrap reruns against it'
export AGENT_PROTOCOL_ROOT="$NON_REGULAR_MARKER_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$CONTENT_CURRENT_TEMPLATE_ROOT"
if python3 "$SETUP_SCRIPT" --repo "$NON_REGULAR_MARKER_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/non-regular-marker.log" 2>&1; then
    fail 'bootstrap accepts a directory standing in for the content marker'
else
    pass 'bootstrap refuses a directory standing in for the content marker'
fi

printf '%s\n' 'Then: the refusal happens before any destructive copy, not after one'
assert_contains "$TMPDIR_ROOT/non-regular-marker.log" 'Refusing to treat non-regular path as the overlay content marker' 'the non-regular marker path is named in the refusal'
assert_contains "$NON_REGULAR_GIT_COMMON" 'repository-specific overlay customization' 'the refusal is caught before the git extension tree is force-copied'
assert_file "$NON_REGULAR_MARKER_PATH/sentinel.txt" 'the non-regular marker path and its contents are never touched'
assert_contains "$NON_REGULAR_MARKER_PATH/sentinel.txt" 'do not delete me' 'the sentinel content inside it survives untouched'

printf '%s\n' 'Given: an overlay that is ALSO shape-incompatible for an unrelated reason, with the same non-regular marker path'
SHAPE_AND_NON_REGULAR_REPO="$TMPDIR_ROOT/shape-and-non-regular-marker-repo"
SHAPE_AND_NON_REGULAR_PROTOCOL_ROOT="$TMPDIR_ROOT/shape-and-non-regular-marker-protocol"
install_overlay_fixture "$SHAPE_AND_NON_REGULAR_REPO" "$UNMARKED_TEMPLATE_ROOT"
customize_installed_overlay "$SHAPE_AND_NON_REGULAR_REPO"
SHAPE_AND_NON_REGULAR_MARKER_PATH="$SHAPE_AND_NON_REGULAR_REPO/.specify/extensions/git/scripts/bash/.speckit-overlay-content"
mkdir -p "$SHAPE_AND_NON_REGULAR_MARKER_PATH"
printf '%s\n' 'do not delete me either' > "$SHAPE_AND_NON_REGULAR_MARKER_PATH/sentinel.txt"

printf '%s\n' 'When: bootstrap reruns against a marked template, which would otherwise report this overlay shape-incompatible'
export AGENT_PROTOCOL_ROOT="$SHAPE_AND_NON_REGULAR_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$MARKED_TEMPLATE_ROOT"
if python3 "$SETUP_SCRIPT" --repo "$SHAPE_AND_NON_REGULAR_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/shape-and-non-regular-marker.log" 2>&1; then
    fail 'bootstrap accepts a non-regular marker even when the overlay is also shape-incompatible'
else
    pass 'bootstrap refuses a non-regular marker even when the overlay is also shape-incompatible'
fi

printf '%s\n' 'Then: the refusal happens before the shape-driven refresh ever reaches the git, shell, or skill trees'
assert_contains "$TMPDIR_ROOT/shape-and-non-regular-marker.log" 'Refusing to treat non-regular path as the overlay content marker' 'the non-regular marker path is named in the refusal'
assert_not_contains "$TMPDIR_ROOT/shape-and-non-regular-marker.log" 'replacing incompatible Spec Kit git extension' 'the shape-incompatibility message never gets a chance to print'
assert_contains "$SHAPE_AND_NON_REGULAR_REPO/.specify/extensions/git/scripts/bash/git-common.sh" 'repository-specific overlay customization' 'the git extension tree is never force-copied'
assert_contains "$SHAPE_AND_NON_REGULAR_REPO/.specify/shell/select-worktree.sh" 'repository-specific shell customization' 'the shell tree is never force-copied either'
assert_contains "$SHAPE_AND_NON_REGULAR_REPO/.claude/skills/speckit-specify/SKILL.md" 'repository-specific overlay skill customization' 'nor are the skill overlays'
assert_file "$SHAPE_AND_NON_REGULAR_MARKER_PATH/sentinel.txt" 'the non-regular marker path and its contents are never touched'

printf '%s\n' 'When: an unmarked template meets an unmarked installed overlay'
LEGACY_OVERLAY_REPO="$TMPDIR_ROOT/legacy-overlay-repo"
LEGACY_OVERLAY_PROTOCOL_ROOT="$TMPDIR_ROOT/legacy-overlay-protocol"
LEGACY_OVERLAY_LINK="$LEGACY_OVERLAY_REPO/.codex/skills/speckit-git-feature"
install_overlay_fixture "$LEGACY_OVERLAY_REPO" "$UNMARKED_TEMPLATE_ROOT"
customize_installed_overlay "$LEGACY_OVERLAY_REPO"
rm -rf "$LEGACY_OVERLAY_LINK"
ln -s "$LINKED_OVERLAY_EXTERNAL" "$LEGACY_OVERLAY_LINK"
export AGENT_PROTOCOL_ROOT="$LEGACY_OVERLAY_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$UNMARKED_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$LEGACY_OVERLAY_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/legacy-overlay.log" 2>&1; then
    printf '%s\n' 'FAIL: legacy-overlay bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/legacy-overlay.log"
    exit 1
fi

printf '%s\n' 'Then: no marker is demanded of an overlay whose templates do not carry one'
assert_not_contains "$TMPDIR_ROOT/legacy-overlay.log" 'replacing incompatible Spec Kit git extension' 'unmarked templates demand no marker'
assert_contains "$LEGACY_OVERLAY_REPO/.specify/extensions/git/scripts/bash/git-common.sh" 'repository-specific overlay customization' 'unmarked templates preserve the installed overlay'
assert_contains "$LEGACY_OVERLAY_REPO/.specify/shell/select-worktree.sh" 'repository-specific shell customization' 'unmarked templates preserve the shell tree'
assert_regular_directory "$LEGACY_OVERLAY_LINK" 'a symlinked overlay skill is replaced even without a forced refresh'
assert_contains "$LEGACY_OVERLAY_LINK/SKILL.md" 'fixture overlay skill codex/speckit-git-feature' 'the compatible-overlay replacement installs the overlay skill'
assert_contains "$LINKED_OVERLAY_EXTERNAL/SKILL.md" 'external validator skill' 'the compatible-overlay replacement leaves the link target untouched'

printf '%s\n' 'Given: an unmarked template and an unmarked installed overlay, with a non-regular entry at the newly-reserved marker path'
LEGACY_NON_REGULAR_REPO="$TMPDIR_ROOT/legacy-non-regular-marker-repo"
LEGACY_NON_REGULAR_PROTOCOL_ROOT="$TMPDIR_ROOT/legacy-non-regular-marker-protocol"
install_overlay_fixture "$LEGACY_NON_REGULAR_REPO" "$UNMARKED_TEMPLATE_ROOT"
customize_installed_overlay "$LEGACY_NON_REGULAR_REPO"
LEGACY_NON_REGULAR_MARKER_PATH="$LEGACY_NON_REGULAR_REPO/.specify/extensions/git/scripts/bash/.speckit-overlay-content"
mkdir -p "$LEGACY_NON_REGULAR_MARKER_PATH"
printf '%s\n' 'coincidental pre-existing content' > "$LEGACY_NON_REGULAR_MARKER_PATH/unrelated.txt"

printf '%s\n' 'When: bootstrap reruns an unmarked template against it'
export AGENT_PROTOCOL_ROOT="$LEGACY_NON_REGULAR_PROTOCOL_ROOT"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$UNMARKED_TEMPLATE_ROOT"
if ! python3 "$SETUP_SCRIPT" --repo "$LEGACY_NON_REGULAR_REPO" "${OVERLAY_REFRESH_FLAGS[@]}" \
    > "$TMPDIR_ROOT/legacy-non-regular-marker.log" 2>&1; then
    printf '%s\n' 'FAIL: legacy-non-regular-marker bootstrap invocation failed:'
    cat "$TMPDIR_ROOT/legacy-non-regular-marker.log"
    exit 1
fi

printf '%s\n' 'Then: an unmarked template is unaffected by whatever coincidentally sits at the reserved marker path'
assert_not_contains "$TMPDIR_ROOT/legacy-non-regular-marker.log" 'Refusing to treat non-regular path as the overlay content marker' 'a legacy rerun never validates a path it will never read or write'
assert_contains "$LEGACY_NON_REGULAR_REPO/.specify/extensions/git/scripts/bash/git-common.sh" 'repository-specific overlay customization' 'the legacy overlay keeps its customization, unaffected'
assert_file "$LEGACY_NON_REGULAR_MARKER_PATH/unrelated.txt" 'the coincidental directory at the marker path is left alone'
assert_contains "$LEGACY_NON_REGULAR_MARKER_PATH/unrelated.txt" 'coincidental pre-existing content' 'its content is never touched either'

# Local exclude: the folders a run creates at the top of the repository, when
# untracked and not yet ignored, get an anchored `/F/` line in the
# repository's own exclude file (`git rev-parse --git-path info/exclude`), so a
# fresh clone shows them neither as untracked nor in `git status`. Folders only,
# never `.github`, and never a root file.
printf '%s\n' 'Given: a fresh repository, a Specify CLI that creates .specify/ and an integration folder, and the agent folders the tool creates'
LOCAL_EXCLUDE_ROOT="$TMPDIR_ROOT/local-exclude"
LOCAL_EXCLUDE_BIN="$LOCAL_EXCLUDE_ROOT/bin"
LOCAL_EXCLUDE_HOME="$LOCAL_EXCLUDE_ROOT/home"
LOCAL_EXCLUDE_PROTOCOL_ROOT="$LOCAL_EXCLUDE_ROOT/protocol"
LOCAL_EXCLUDE_EMPTY_TEMPLATE="$LOCAL_EXCLUDE_ROOT/empty-git-template"
LOCAL_EXCLUDE_FOLDERS=(.specify .agents .augment .claude .codex .cursor .gemini .junie .kilocode .roo .trae .vibe .windsurf)
mkdir -p "$LOCAL_EXCLUDE_BIN" "$LOCAL_EXCLUDE_HOME" "$LOCAL_EXCLUDE_PROTOCOL_ROOT" "$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
cat > "$LOCAL_EXCLUDE_BIN/specify" <<'EOF'
#!/usr/bin/env bash
mkdir -p .specify/templates .gemini/commands
printf '%s\n' '{"integration":"gemini"}' > .specify/init-options.json
printf '%s\n' '{"integration":"gemini"}' > .specify/integration.json
printf '%s\n' '# Spec template' > .specify/templates/spec-template.md
printf '%s\n' '# Specify command' > .gemini/commands/speckit.specify.toml
EOF
chmod 0755 "$LOCAL_EXCLUDE_BIN/specify"

run_local_exclude_bootstrap() {
    local repo="$1"
    local log_file="$2"
    shift 2
    # The tool reads only the fixture's git config: no system file, and the
    # global and XDG files under the fixture's HOME. On the CI runner (git
    # 2.56.0) a system, global or XDG config that trusts /tmp repositories would
    # keep git from refusing the dubious-ownership runs below, and the step
    # would write its lines.
    HOME="$LOCAL_EXCLUDE_HOME" \
        GIT_CONFIG_NOSYSTEM=1 \
        GIT_CONFIG_GLOBAL="$LOCAL_EXCLUDE_HOME/.gitconfig" \
        XDG_CONFIG_HOME="$LOCAL_EXCLUDE_HOME/.config" \
        AGENT_PROTOCOL_ROOT="$LOCAL_EXCLUDE_PROTOCOL_ROOT" \
        OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT" \
        PATH="${LOCAL_EXCLUDE_PATH_FRONT:+$LOCAL_EXCLUDE_PATH_FRONT:}$LOCAL_EXCLUDE_BIN:/usr/bin:/bin" \
        python3 "$SETUP_SCRIPT" \
        --repo "$repo" \
        --integration gemini \
        --no-speckit-registration \
        --no-worktrees \
        --no-skill-shape-blocks \
        --no-skill-routing-blocks \
        --no-global-agent-pointers \
        "$@" > "$log_file" 2>&1
}

make_local_exclude_repo() {
    local repo="$1"
    shift
    git init -q -b main "$@" "$repo"
    printf '%s\n' 'local exclude fixture' > "$repo/README.md"
    git_fixture -C "$repo" add README.md
    git_fixture -C "$repo" commit -q -m 'initial local exclude fixture'
}

local_exclude_ignore_exit() {
    local repo="$1"
    local path_name="$2"
    local result=0
    git -C "$repo" check-ignore -q -- "$path_name" || result=$?
    printf '%s\n' "$result"
}

local_exclude_line_count() {
    local exclude_file="$1"
    local line="$2"
    if [[ -f "$exclude_file" ]]; then
        grep -Fxc -- "$line" "$exclude_file" || true
    else
        printf '%s\n' 0
    fi
}

local_exclude_inode_changed() {
    local file="$1"
    local before="$2"
    if [[ "$(stat -c '%i' "$file")" != "$before" ]]; then
        printf '%s\n' changed
    else
        printf '%s\n' same
    fi
}

local_exclude_shim_seen() {
    local notes="$1"
    local state="$2"
    local pattern="$3"
    if grep -Eq -- "^$state .*$pattern" "$notes"; then
        printf '%s\n' yes
    else
        printf '%s\n' no
    fi
}

LOCAL_EXCLUDE_REPO="$LOCAL_EXCLUDE_ROOT/fresh-repo"
LOCAL_EXCLUDE_FILE="$LOCAL_EXCLUDE_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_REPO"
# git makes its stock exclude file with the creator's umask: 0644 here keeps the
# mode check after the run independent of it.
chmod 0644 "$LOCAL_EXCLUDE_FILE"
cp "$LOCAL_EXCLUDE_FILE" "$LOCAL_EXCLUDE_ROOT/fresh-exclude.before"
LOCAL_EXCLUDE_FRESH_INODE="$(stat -c '%i' "$LOCAL_EXCLUDE_FILE")"
git -C "$LOCAL_EXCLUDE_REPO" ls-files > "$LOCAL_EXCLUDE_ROOT/fresh-ls-files.before"

printf '%s\n' 'When: bootstrap initializes the fresh repository'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_REPO" "$LOCAL_EXCLUDE_ROOT/fresh.log"; then
    pass 'local exclude: the fresh bootstrap succeeds'
else
    fail 'local exclude: the fresh bootstrap succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/fresh.log"
fi

printf '%s\n' 'Then: .specify/ and every agent folder the run created are ignored through the exclude file, each line once'
git -C "$LOCAL_EXCLUDE_REPO" status --porcelain > "$LOCAL_EXCLUDE_ROOT/fresh-status.after"
for folder in "${LOCAL_EXCLUDE_FOLDERS[@]}"; do
    assert_regular_directory "$LOCAL_EXCLUDE_REPO/$folder" "local exclude: the run created $folder/"
    assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_REPO" "$folder/")" 0 "local exclude: git check-ignore passes for $folder/"
    assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_FILE" "/$folder/")" 1 "local exclude: the exclude file carries /$folder/ once"
    assert_not_contains "$LOCAL_EXCLUDE_ROOT/fresh-status.after" "$folder/" "local exclude: git status does not list $folder/"
    assert_contains "$LOCAL_EXCLUDE_ROOT/fresh.log" "added /$folder/ to $LOCAL_EXCLUDE_FILE" "local exclude: the log names /$folder/ and the file it went to"
done
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_FILE" '/.kiro/')" 0 'local exclude: a candidate folder the run did not create gets no line'
assert_equal "$(git -C "$LOCAL_EXCLUDE_REPO" ls-files -- .specify)" '' 'local exclude: no file under .specify/ is tracked'
assert_equal "$(git -C "$LOCAL_EXCLUDE_REPO" ls-files)" "$(cat "$LOCAL_EXCLUDE_ROOT/fresh-ls-files.before")" 'local exclude: git ls-files is unchanged'
if head -c "$(stat -c '%s' "$LOCAL_EXCLUDE_ROOT/fresh-exclude.before")" "$LOCAL_EXCLUDE_FILE" | cmp -s - "$LOCAL_EXCLUDE_ROOT/fresh-exclude.before"; then
    pass 'local exclude: the exclude file keeps its existing bytes first'
else
    fail 'local exclude: the exclude file keeps its existing bytes first'
fi
assert_mode "$LOCAL_EXCLUDE_FILE" 644 "local exclude: git's stock exclude file is still 0644"
assert_equal "$(local_exclude_inode_changed "$LOCAL_EXCLUDE_FILE" "$LOCAL_EXCLUDE_FRESH_INODE")" changed 'local exclude: a real run replaces the exclude file by a rename, not in place'

printf '%s\n' 'Then: .github/ and the root context files are never excluded'
assert_regular_directory "$LOCAL_EXCLUDE_REPO/.github" 'local exclude: the run created an untracked .github/'
assert_not_contains "$LOCAL_EXCLUDE_FILE" '.github' 'local exclude: an untracked .github/ gets no exclude line'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_REPO" .github/)" 1 'local exclude: .github/ stays visible to git'
assert_contains "$LOCAL_EXCLUDE_ROOT/fresh-status.after" '?? .github/' 'local exclude: git status still lists the untracked .github/'
for root_file in AGENTS.md CLAUDE.md GEMINI.md; do
    assert_not_contains "$LOCAL_EXCLUDE_FILE" "$root_file" "local exclude: the root file $root_file gets no exclude line"
    assert_contains "$LOCAL_EXCLUDE_ROOT/fresh-status.after" "?? $root_file" "local exclude: git status still lists $root_file"
done

printf '%s\n' 'When: bootstrap runs again over the same repository'
cp "$LOCAL_EXCLUDE_FILE" "$LOCAL_EXCLUDE_ROOT/fresh-exclude.first"
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_REPO" "$LOCAL_EXCLUDE_ROOT/fresh-second.log"; then
    pass 'local exclude: the second bootstrap succeeds'
else
    fail 'local exclude: the second bootstrap succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/fresh-second.log"
fi

printf '%s\n' 'Then: no exclude line is repeated and the log says the file is unchanged'
if cmp -s "$LOCAL_EXCLUDE_ROOT/fresh-exclude.first" "$LOCAL_EXCLUDE_FILE"; then
    pass 'local exclude: a second run leaves the exclude file byte-for-byte unchanged'
else
    fail 'local exclude: a second run changes the exclude file'
fi
assert_contains "$LOCAL_EXCLUDE_ROOT/fresh-second.log" "unchanged $LOCAL_EXCLUDE_FILE" 'local exclude: the second run logs the exclude file as unchanged'
assert_not_contains "$LOCAL_EXCLUDE_ROOT/fresh-second.log" 'added /' 'local exclude: the second run adds no line'
for folder in "${LOCAL_EXCLUDE_FOLDERS[@]}"; do
    assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_FILE" "/$folder/")" 1 "local exclude: after a second run /$folder/ is still there once"
done
assert_equal "$(grep -c '^# setup-openspeckit' "$LOCAL_EXCLUDE_FILE" || true)" 1 'local exclude: the comment line is written once'

printf '%s\n' 'Given: a repository whose tracked .gitignore already ignores .claude/'
LOCAL_EXCLUDE_GITIGNORE_REPO="$LOCAL_EXCLUDE_ROOT/gitignore-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_GITIGNORE_REPO"
printf '%s\n' '/.claude/' > "$LOCAL_EXCLUDE_GITIGNORE_REPO/.gitignore"
git_fixture -C "$LOCAL_EXCLUDE_GITIGNORE_REPO" add .gitignore
git_fixture -C "$LOCAL_EXCLUDE_GITIGNORE_REPO" commit -q -m 'ignore .claude'

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_GITIGNORE_REPO" "$LOCAL_EXCLUDE_ROOT/gitignore.log"; then
    pass 'local exclude: the bootstrap with a tracked .gitignore succeeds'
else
    fail 'local exclude: the bootstrap with a tracked .gitignore succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/gitignore.log"
fi

printf '%s\n' 'Then: the folder already ignored gets no exclude line, and the others do'
LOCAL_EXCLUDE_GITIGNORE_FILE="$LOCAL_EXCLUDE_GITIGNORE_REPO/.git/info/exclude"
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_GITIGNORE_FILE" '/.claude/')" 0 'local exclude: a folder the .gitignore ignores gets no exclude line'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_GITIGNORE_REPO" .claude/)" 0 'local exclude: .claude/ stays ignored through the .gitignore'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_GITIGNORE_FILE" '/.specify/')" 1 'local exclude: .specify/ is still excluded beside a .gitignore'

printf '%s\n' 'Given: a repository that tracks .claude/settings.json and .github/workflows/ci.yml, with .kiro a symlink'
LOCAL_EXCLUDE_TRACKED_REPO="$LOCAL_EXCLUDE_ROOT/tracked-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_TRACKED_REPO"
mkdir -p "$LOCAL_EXCLUDE_TRACKED_REPO/.claude" "$LOCAL_EXCLUDE_TRACKED_REPO/.github/workflows" "$LOCAL_EXCLUDE_ROOT/kiro-target"
printf '%s\n' '{}' > "$LOCAL_EXCLUDE_TRACKED_REPO/.claude/settings.json"
printf '%s\n' 'name: ci' > "$LOCAL_EXCLUDE_TRACKED_REPO/.github/workflows/ci.yml"
git_fixture -C "$LOCAL_EXCLUDE_TRACKED_REPO" add .claude/settings.json .github/workflows/ci.yml
git_fixture -C "$LOCAL_EXCLUDE_TRACKED_REPO" commit -q -m 'track agent settings and a workflow'
ln -s "$LOCAL_EXCLUDE_ROOT/kiro-target" "$LOCAL_EXCLUDE_TRACKED_REPO/.kiro"

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_TRACKED_REPO" "$LOCAL_EXCLUDE_ROOT/tracked.log"; then
    pass 'local exclude: the bootstrap with tracked agent files succeeds'
else
    fail 'local exclude: the bootstrap with tracked agent files succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/tracked.log"
fi

printf '%s\n' 'Then: a folder with a tracked file, .github/ and a symlinked folder get no exclude line'
LOCAL_EXCLUDE_TRACKED_FILE="$LOCAL_EXCLUDE_TRACKED_REPO/.git/info/exclude"
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_TRACKED_FILE" '/.claude/')" 0 'local exclude: a folder with a tracked file gets no exclude line'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_TRACKED_REPO" .claude/)" 1 'local exclude: a folder with a tracked file stays visible to git'
assert_not_contains "$LOCAL_EXCLUDE_TRACKED_FILE" '.github' 'local exclude: a tracked .github/ gets no exclude line'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_TRACKED_FILE" '/.kiro/')" 0 'local exclude: a symlinked folder gets no exclude line'
assert_equal "$(git -C "$LOCAL_EXCLUDE_TRACKED_REPO" ls-files -- .claude .github)" "$(printf '%s\n' .claude/settings.json .github/workflows/ci.yml)" 'local exclude: the tracked agent files stay tracked'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_TRACKED_FILE" '/.specify/')" 1 'local exclude: .specify/ is excluded beside tracked agent files'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_TRACKED_FILE" '/.codex/')" 1 'local exclude: a wholly untracked agent folder is excluded beside tracked ones'

printf '%s\n' 'Given: repositories with untracked .specify/ and .claude/, one with the stock exclude file and one with no info/ directory'
LOCAL_EXCLUDE_DRY_REPO="$LOCAL_EXCLUDE_ROOT/dry-repo"
LOCAL_EXCLUDE_DRY_FILE="$LOCAL_EXCLUDE_DRY_REPO/.git/info/exclude"
LOCAL_EXCLUDE_BARE_INFO_REPO="$LOCAL_EXCLUDE_ROOT/no-info-repo"
LOCAL_EXCLUDE_BARE_INFO_FILE="$LOCAL_EXCLUDE_BARE_INFO_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_DRY_REPO"
make_local_exclude_repo "$LOCAL_EXCLUDE_BARE_INFO_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
for dry_repo in "$LOCAL_EXCLUDE_DRY_REPO" "$LOCAL_EXCLUDE_BARE_INFO_REPO"; do
    seed_speckit_state "$dry_repo"
    mkdir -p "$dry_repo/.claude/notes"
    printf '%s\n' 'untracked note' > "$dry_repo/.claude/notes/note.md"
done
cp "$LOCAL_EXCLUDE_DRY_FILE" "$LOCAL_EXCLUDE_ROOT/dry-exclude.before"

printf '%s\n' 'When: bootstrap runs with --dry-run in both'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_DRY_REPO" "$LOCAL_EXCLUDE_ROOT/dry.log" --dry-run \
    && run_local_exclude_bootstrap "$LOCAL_EXCLUDE_BARE_INFO_REPO" "$LOCAL_EXCLUDE_ROOT/dry-no-info.log" --dry-run; then
    pass 'local exclude: both dry runs succeed'
else
    fail 'local exclude: both dry runs succeed'
    cat "$LOCAL_EXCLUDE_ROOT/dry.log" "$LOCAL_EXCLUDE_ROOT/dry-no-info.log"
fi

printf '%s\n' 'Then: the exclude file is byte-identical or still absent, and the log says what would be added'
if cmp -s "$LOCAL_EXCLUDE_ROOT/dry-exclude.before" "$LOCAL_EXCLUDE_DRY_FILE"; then
    pass 'local exclude: --dry-run leaves the exclude file byte-identical'
else
    fail 'local exclude: --dry-run changes the exclude file'
fi
assert_not_exists "$LOCAL_EXCLUDE_BARE_INFO_FILE" 'local exclude: --dry-run leaves an absent exclude file absent'
assert_not_exists "$LOCAL_EXCLUDE_BARE_INFO_REPO/.git/info" 'local exclude: --dry-run creates no info/ directory'
assert_contains "$LOCAL_EXCLUDE_ROOT/dry.log" "would add /.specify/ to $LOCAL_EXCLUDE_DRY_FILE" 'local exclude: --dry-run logs the .specify/ line it would add'
assert_contains "$LOCAL_EXCLUDE_ROOT/dry.log" "would add /.claude/ to $LOCAL_EXCLUDE_DRY_FILE" 'local exclude: --dry-run logs the agent folder line it would add'
assert_contains "$LOCAL_EXCLUDE_ROOT/dry-no-info.log" "would add /.specify/ to $LOCAL_EXCLUDE_BARE_INFO_FILE" 'local exclude: --dry-run logs the line it would add to an absent exclude file'
assert_contains "$LOCAL_EXCLUDE_ROOT/dry.log" "folders the run would create are decided by a real run: $LOCAL_EXCLUDE_DRY_FILE" 'local exclude: --dry-run with lines to add also says a real run decides the folders it would create'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_DRY_REPO" .specify/)" 1 'local exclude: after --dry-run .specify/ is still not ignored'

printf '%s\n' 'When: bootstrap runs for real where info/ is missing'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_BARE_INFO_REPO" "$LOCAL_EXCLUDE_ROOT/no-info.log"; then
    pass 'local exclude: the bootstrap without info/ succeeds'
else
    fail 'local exclude: the bootstrap without info/ succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/no-info.log"
fi

printf '%s\n' 'Then: info/exclude is created with the lines'
assert_regular_directory "$LOCAL_EXCLUDE_BARE_INFO_REPO/.git/info" 'local exclude: the run creates the missing info/ directory'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_BARE_INFO_FILE" '/.specify/')" 1 'local exclude: the created exclude file carries /.specify/ once'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_BARE_INFO_REPO" .specify/)" 0 'local exclude: .specify/ is ignored once info/exclude is created'
assert_mode "$LOCAL_EXCLUDE_BARE_INFO_FILE" 644 'local exclude: an exclude file created with its info/ directory is 0644'

printf '%s\n' 'Given: a repository whose info/ directory is there with no exclude file in it'
LOCAL_EXCLUDE_NEW_FILE_REPO="$LOCAL_EXCLUDE_ROOT/no-exclude-file-repo"
LOCAL_EXCLUDE_NEW_FILE="$LOCAL_EXCLUDE_NEW_FILE_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_NEW_FILE_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_NEW_FILE_REPO/.git/info"
assert_not_exists "$LOCAL_EXCLUDE_NEW_FILE" 'local exclude: the fixture has no exclude file at all'

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_NEW_FILE_REPO" "$LOCAL_EXCLUDE_ROOT/no-exclude-file.log"; then
    pass 'local exclude: the bootstrap with no exclude file succeeds'
else
    fail 'local exclude: the bootstrap with no exclude file succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/no-exclude-file.log"
fi

printf '%s\n' 'Then: the new exclude file carries the lines and is 0644'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_NEW_FILE" '/.specify/')" 1 'local exclude: the new exclude file carries /.specify/ once'
assert_mode "$LOCAL_EXCLUDE_NEW_FILE" 644 'local exclude: a new exclude file is 0644'

printf '%s\n' 'Given: a linked worktree of a repository'
LOCAL_EXCLUDE_MAIN_REPO="$LOCAL_EXCLUDE_ROOT/worktree-main"
LOCAL_EXCLUDE_LINKED_REPO="$LOCAL_EXCLUDE_ROOT/worktree-linked"
make_local_exclude_repo "$LOCAL_EXCLUDE_MAIN_REPO"
git -C "$LOCAL_EXCLUDE_MAIN_REPO" worktree add -q --detach "$LOCAL_EXCLUDE_LINKED_REPO"

printf '%s\n' 'When: bootstrap runs with the linked worktree as --repo'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_LINKED_REPO" "$LOCAL_EXCLUDE_ROOT/linked.log"; then
    pass 'local exclude: the bootstrap in a linked worktree succeeds'
else
    fail 'local exclude: the bootstrap in a linked worktree succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/linked.log"
fi

printf '%s\n' 'Then: the common git directory exclude file gets the lines, and the worktree sees them'
if [[ -f "$LOCAL_EXCLUDE_LINKED_REPO/.git" ]]; then
    pass 'local exclude: the linked worktree has a .git file, not a directory'
else
    fail 'local exclude: the linked worktree has a .git file, not a directory'
fi
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_MAIN_REPO/.git/info/exclude" '/.specify/')" 1 'local exclude: the common directory exclude file carries /.specify/ once'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_LINKED_REPO" .specify/)" 0 'local exclude: git check-ignore passes for .specify/ in the linked worktree'
assert_contains "$LOCAL_EXCLUDE_ROOT/linked.log" "added /.specify/ to $LOCAL_EXCLUDE_MAIN_REPO/.git/info/exclude" 'local exclude: the log names the common directory exclude file'

printf '%s\n' 'Given: repositories whose info/exclude, or whose info/ directory, is a symlink to a target outside'
LOCAL_EXCLUDE_OUTSIDE="$LOCAL_EXCLUDE_ROOT/outside"
LOCAL_EXCLUDE_LEAF_REPO="$LOCAL_EXCLUDE_ROOT/symlinked-exclude-repo"
LOCAL_EXCLUDE_PARENT_REPO="$LOCAL_EXCLUDE_ROOT/symlinked-info-repo"
mkdir -p "$LOCAL_EXCLUDE_OUTSIDE/info-dir"
printf '%s\n' '# outside exclude file' > "$LOCAL_EXCLUDE_OUTSIDE/exclude"
printf '%s\n' '# outside info exclude file' > "$LOCAL_EXCLUDE_OUTSIDE/info-dir/exclude"
cp "$LOCAL_EXCLUDE_OUTSIDE/exclude" "$LOCAL_EXCLUDE_ROOT/outside-exclude.before"
cp "$LOCAL_EXCLUDE_OUTSIDE/info-dir/exclude" "$LOCAL_EXCLUDE_ROOT/outside-info-exclude.before"
make_local_exclude_repo "$LOCAL_EXCLUDE_LEAF_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_LEAF_REPO/.git/info"
ln -s "$LOCAL_EXCLUDE_OUTSIDE/exclude" "$LOCAL_EXCLUDE_LEAF_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_PARENT_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
ln -s "$LOCAL_EXCLUDE_OUTSIDE/info-dir" "$LOCAL_EXCLUDE_PARENT_REPO/.git/info"

printf '%s\n' 'When: bootstrap runs in each'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_LEAF_REPO" "$LOCAL_EXCLUDE_ROOT/symlinked-exclude.log"; then
    fail 'local exclude: a symlinked exclude file is refused'
else
    pass 'local exclude: a symlinked exclude file is refused'
fi
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_PARENT_REPO" "$LOCAL_EXCLUDE_ROOT/symlinked-info.log"; then
    fail 'local exclude: a symlinked info/ directory is refused'
else
    pass 'local exclude: a symlinked info/ directory is refused'
fi

printf '%s\n' 'Then: the refusals name the unsafe path and the outside targets are unchanged'
assert_contains "$LOCAL_EXCLUDE_ROOT/symlinked-exclude.log" "Refusing unsafe destination path $LOCAL_EXCLUDE_LEAF_REPO/.git/info/exclude: symlink leaf" 'local exclude: the symlinked exclude file refusal names the leaf'
assert_contains "$LOCAL_EXCLUDE_ROOT/symlinked-info.log" "Refusing unsafe destination path $LOCAL_EXCLUDE_PARENT_REPO/.git/info/exclude: symlink parent at $LOCAL_EXCLUDE_PARENT_REPO/.git/info" 'local exclude: the symlinked info/ refusal names the parent'
if cmp -s "$LOCAL_EXCLUDE_ROOT/outside-exclude.before" "$LOCAL_EXCLUDE_OUTSIDE/exclude"; then
    pass 'local exclude: the outside exclude file behind a symlinked leaf is unchanged'
else
    fail 'local exclude: the outside exclude file behind a symlinked leaf changed'
fi
if cmp -s "$LOCAL_EXCLUDE_ROOT/outside-info-exclude.before" "$LOCAL_EXCLUDE_OUTSIDE/info-dir/exclude"; then
    pass 'local exclude: the outside exclude file behind a symlinked info/ is unchanged'
else
    fail 'local exclude: the outside exclude file behind a symlinked info/ changed'
fi
assert_equal "$(ls -A "$LOCAL_EXCLUDE_OUTSIDE/info-dir")" 'exclude' 'local exclude: nothing new is written in the outside info/ target'

# Local exclude, continued: git decides each folder, the caller's git
# environment never moves the lines to another repository, and the last step's
# failures are named. A candidate folder that was there before the run, holding
# only untracked files, is excluded as one the run creates is.
local_exclude_starts_with() {
    local file="$1"
    local before="$2"
    head -c "$(stat -c '%s' "$before")" "$file" | cmp -s - "$before"
}

printf '%s\n' 'Given: a folder inside another repository, as --repo'
LOCAL_EXCLUDE_OUTER_REPO="$LOCAL_EXCLUDE_ROOT/outer-repo"
LOCAL_EXCLUDE_INNER_DIR="$LOCAL_EXCLUDE_OUTER_REPO/sub"
make_local_exclude_repo "$LOCAL_EXCLUDE_OUTER_REPO"
mkdir "$LOCAL_EXCLUDE_INNER_DIR"
cp "$LOCAL_EXCLUDE_OUTER_REPO/.git/info/exclude" "$LOCAL_EXCLUDE_ROOT/outer-exclude.before"

printf '%s\n' 'When: bootstrap runs with that folder as --repo'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_INNER_DIR" "$LOCAL_EXCLUDE_ROOT/outer-sub.log"; then
    pass 'local exclude: the bootstrap in a folder inside another repository succeeds'
else
    fail 'local exclude: the bootstrap in a folder inside another repository succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/outer-sub.log"
fi

printf '%s\n' "Then: the step is skipped, and the outer repository's exclude file is byte-identical"
assert_contains "$LOCAL_EXCLUDE_ROOT/outer-sub.log" "skipped local git excludes: $LOCAL_EXCLUDE_INNER_DIR is not the top of a git work tree" 'local exclude: a folder inside another repository logs the skip'
if cmp -s "$LOCAL_EXCLUDE_ROOT/outer-exclude.before" "$LOCAL_EXCLUDE_OUTER_REPO/.git/info/exclude"; then
    pass "local exclude: the outer repository's exclude file is byte-identical"
else
    fail "local exclude: the outer repository's exclude file changed"
fi

printf '%s\n' 'Given: a folder in no repository at all, with git told not to look above the test folder'
LOCAL_EXCLUDE_NO_REPO="$LOCAL_EXCLUDE_ROOT/no-repo-at-all"
mkdir "$LOCAL_EXCLUDE_NO_REPO"

printf '%s\n' 'When: bootstrap runs with that folder as --repo'
if GIT_CEILING_DIRECTORIES="$LOCAL_EXCLUDE_ROOT" LC_ALL=C run_local_exclude_bootstrap "$LOCAL_EXCLUDE_NO_REPO" "$LOCAL_EXCLUDE_ROOT/no-repo.log"; then
    pass 'local exclude: the bootstrap in a folder in no repository succeeds'
else
    fail 'local exclude: the bootstrap in a folder in no repository succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/no-repo.log"
fi

printf '%s\n' 'Then: the skip keeps its plain wording and does not read like a failed git call'
assert_contains "$LOCAL_EXCLUDE_ROOT/no-repo.log" "skipped local git excludes: $LOCAL_EXCLUDE_NO_REPO is not the top of a git work tree" 'local exclude: a folder in no repository logs the plain skip'
assert_not_contains "$LOCAL_EXCLUDE_ROOT/no-repo.log" 'git rev-parse failed' 'local exclude: a folder in no repository is not reported as a failed git call'
assert_not_exists "$LOCAL_EXCLUDE_NO_REPO/.git" 'local exclude: a folder in no repository gets no git directory'

printf '%s\n' 'Given: an exclude file whose last line, *.swp, has no final newline'
LOCAL_EXCLUDE_NO_NEWLINE_REPO="$LOCAL_EXCLUDE_ROOT/no-final-newline-repo"
LOCAL_EXCLUDE_NO_NEWLINE_FILE="$LOCAL_EXCLUDE_NO_NEWLINE_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_NO_NEWLINE_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_NO_NEWLINE_REPO/.git/info"
printf '%s' '*.swp' > "$LOCAL_EXCLUDE_NO_NEWLINE_FILE"
printf '%s\n' 'scratch' > "$LOCAL_EXCLUDE_NO_NEWLINE_REPO/notes.swp"

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_NO_NEWLINE_REPO" "$LOCAL_EXCLUDE_ROOT/no-final-newline.log"; then
    pass 'local exclude: the bootstrap with no final newline succeeds'
else
    fail 'local exclude: the bootstrap with no final newline succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/no-final-newline.log"
fi

printf '%s\n' "Then: the user's pattern stays whole and working, and the block starts on its own line"
assert_equal "$(sed -n '1p' "$LOCAL_EXCLUDE_NO_NEWLINE_FILE")" '*.swp' 'local exclude: the last pattern keeps its own line'
assert_equal "$(sed -n '2p' "$LOCAL_EXCLUDE_NO_NEWLINE_FILE")" '# setup-openspeckit: local Speckit and agent folders, untracked here' 'local exclude: the block starts on the next line'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_NO_NEWLINE_REPO" notes.swp)" 0 'local exclude: the last pattern still ignores notes.swp'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_NO_NEWLINE_REPO" .specify/)" 0 'local exclude: .specify/ is ignored after a file with no final newline'

printf '%s\n' "Given: another repository that tracks .specify/ and .claude/ files, and a caller whose GIT_DIR, GIT_COMMON_DIR, GIT_INDEX_FILE, GIT_WORK_TREE or GIT_OBJECT_DIRECTORY names it"
LOCAL_EXCLUDE_OTHER_REPO="$LOCAL_EXCLUDE_ROOT/other-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_OTHER_REPO"
mkdir "$LOCAL_EXCLUDE_OTHER_REPO/.specify" "$LOCAL_EXCLUDE_OTHER_REPO/.claude"
printf '%s\n' 'tracked elsewhere' > "$LOCAL_EXCLUDE_OTHER_REPO/.specify/tracked.md"
printf '%s\n' '{}' > "$LOCAL_EXCLUDE_OTHER_REPO/.claude/settings.json"
git_fixture -C "$LOCAL_EXCLUDE_OTHER_REPO" add .specify/tracked.md .claude/settings.json
git_fixture -C "$LOCAL_EXCLUDE_OTHER_REPO" commit -q -m 'track .specify and .claude files'
cp "$LOCAL_EXCLUDE_OTHER_REPO/.git/info/exclude" "$LOCAL_EXCLUDE_ROOT/other-exclude.before"
cp "$LOCAL_EXCLUDE_OTHER_REPO/.git/index" "$LOCAL_EXCLUDE_ROOT/other-index.before"
# git 2.43 lets GIT_OBJECT_DIRECTORY change no answer the step asks for, so its
# pass is no proof by itself: the git that lists a name no real variable has,
# further down, pins that the list is git's and not the tool's.
for git_variable in GIT_DIR GIT_COMMON_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY; do
    case "$git_variable" in
        GIT_INDEX_FILE) git_value="$LOCAL_EXCLUDE_OTHER_REPO/.git/index" ;;
        GIT_WORK_TREE) git_value="$LOCAL_EXCLUDE_OTHER_REPO" ;;
        GIT_OBJECT_DIRECTORY) git_value="$LOCAL_EXCLUDE_OTHER_REPO/.git/objects" ;;
        *) git_value="$LOCAL_EXCLUDE_OTHER_REPO/.git" ;;
    esac
    env_repo="$LOCAL_EXCLUDE_ROOT/caller-$git_variable-repo"
    make_local_exclude_repo "$env_repo"

    printf '%s\n' "When: bootstrap runs on a fresh repository with $git_variable set to the other repository"
    if (export "$git_variable=$git_value"; run_local_exclude_bootstrap "$env_repo" "$LOCAL_EXCLUDE_ROOT/caller-$git_variable.log"); then
        pass "local exclude: the bootstrap with $git_variable set succeeds"
    else
        fail "local exclude: the bootstrap with $git_variable set succeeds"
        cat "$LOCAL_EXCLUDE_ROOT/caller-$git_variable.log"
    fi

    printf '%s\n' "Then: the target repository gets its lines, and the other repository's exclude file and index are byte-identical"
    for folder in .specify .claude; do
        assert_equal "$(local_exclude_line_count "$env_repo/.git/info/exclude" "/$folder/")" 1 "local exclude: with $git_variable set the target exclude file carries /$folder/ once"
    done
    assert_equal "$(local_exclude_ignore_exit "$env_repo" .specify/)" 0 "local exclude: with $git_variable set git check-ignore passes for .specify/ in the target"
    assert_contains "$LOCAL_EXCLUDE_ROOT/caller-$git_variable.log" "added /.specify/ to $env_repo/.git/info/exclude" "local exclude: with $git_variable set the log names the target exclude file"
    if cmp -s "$LOCAL_EXCLUDE_ROOT/other-exclude.before" "$LOCAL_EXCLUDE_OTHER_REPO/.git/info/exclude"; then
        pass "local exclude: with $git_variable set the other repository's exclude file is byte-identical"
    else
        fail "local exclude: with $git_variable set the other repository's exclude file changed"
    fi
    if cmp -s "$LOCAL_EXCLUDE_ROOT/other-index.before" "$LOCAL_EXCLUDE_OTHER_REPO/.git/index"; then
        pass "local exclude: with $git_variable set the other repository's index is byte-identical"
    else
        fail "local exclude: with $git_variable set the other repository's index changed"
    fi
done

printf '%s\n' "Given: git told to treat every repository as another user's, and callers that name safe.directory only through the environment"
LOCAL_EXCLUDE_OWNER_CONTROL_REPO="$LOCAL_EXCLUDE_ROOT/owner-control-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_OWNER_CONTROL_REPO"
cp "$LOCAL_EXCLUDE_OWNER_CONTROL_REPO/.git/info/exclude" "$LOCAL_EXCLUDE_ROOT/owner-control-exclude.before"
make_local_exclude_repo "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_COUNT-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_PARAMETERS-repo"

# The three owner runs rest on git refusing their repositories on
# GIT_TEST_ASSUME_DIFFERENT_OWNER alone, so that only a safe.directory the run
# is handed (GIT_CONFIG_COUNT, GIT_CONFIG_PARAMETERS) can make the step write.
# Ask plain git first, in the control's environment: the fixture's HOME, no
# system config, a global and an XDG config under the fixture, and no config
# from the environment (a count of 0 reads no GIT_CONFIG_KEY_n or VALUE_n). A
# git that does not refuse here is trusted by something this test does not
# control, and then none of the three runs proves anything about trust: their
# trust assertions are one SKIP.
local_exclude_control_git() {
    HOME="$LOCAL_EXCLUDE_HOME" \
        GIT_CONFIG_NOSYSTEM=1 \
        GIT_CONFIG_GLOBAL="$LOCAL_EXCLUDE_HOME/.gitconfig" \
        XDG_CONFIG_HOME="$LOCAL_EXCLUDE_HOME/.config" \
        GIT_CONFIG_COUNT=0 \
        GIT_CONFIG_PARAMETERS='' \
        GIT_TEST_ASSUME_DIFFERENT_OWNER=1 \
        LC_ALL=C \
        git "$@"
}
LOCAL_EXCLUDE_OWNER_SKIP=""
LOCAL_EXCLUDE_OWNER_PROBE_STATUS=0
LOCAL_EXCLUDE_OWNER_PROBE="$(local_exclude_control_git -C "$LOCAL_EXCLUDE_OWNER_CONTROL_REPO" rev-parse --git-dir 2>&1)" || LOCAL_EXCLUDE_OWNER_PROBE_STATUS=$?
if [[ "$LOCAL_EXCLUDE_OWNER_PROBE_STATUS" != 0 ]] && [[ "$LOCAL_EXCLUDE_OWNER_PROBE" == *'dubious ownership'* ]]; then
    pass 'local exclude: plain git refuses the control repository as another user'"'"'s, with the fixture config alone'
else
    LOCAL_EXCLUDE_SAFE_DIRECTORY="$(local_exclude_control_git config --show-origin --get-all safe.directory 2>&1 | tr '\n' ' ' || true)"
    LOCAL_EXCLUDE_OWNER_SKIP="SKIP: local exclude: plain git does not report dubious ownership for the control repository, so the trust assertions of the three owner runs are skipped ($(git --version); rev-parse exited $LOCAL_EXCLUDE_OWNER_PROBE_STATUS; safe.directory: ${LOCAL_EXCLUDE_SAFE_DIRECTORY:-none})"
fi

printf '%s\n' 'When: bootstrap runs in each, with no safe.directory, with GIT_CONFIG_COUNT and its key and value, and with GIT_CONFIG_PARAMETERS'
if GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_COUNT=0 GIT_CONFIG_PARAMETERS='' LC_ALL=C run_local_exclude_bootstrap "$LOCAL_EXCLUDE_OWNER_CONTROL_REPO" "$LOCAL_EXCLUDE_ROOT/owner-control.log"; then
    pass 'local exclude: the bootstrap in a repository git refuses succeeds'
else
    fail 'local exclude: the bootstrap in a repository git refuses succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/owner-control.log"
fi
if GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' run_local_exclude_bootstrap "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_COUNT-repo" "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_COUNT.log"; then
    pass 'local exclude: the bootstrap with safe.directory in GIT_CONFIG_COUNT succeeds'
else
    fail 'local exclude: the bootstrap with safe.directory in GIT_CONFIG_COUNT succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_COUNT.log"
fi
if GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_PARAMETERS="'safe.directory=*'" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_PARAMETERS-repo" "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_PARAMETERS.log"; then
    pass 'local exclude: the bootstrap with safe.directory in GIT_CONFIG_PARAMETERS succeeds'
else
    fail 'local exclude: the bootstrap with safe.directory in GIT_CONFIG_PARAMETERS succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/owner-GIT_CONFIG_PARAMETERS.log"
fi

printf '%s\n' "Then: with no safe.directory the step is a skip that gives git's message and writes nothing, and with it in the caller's environment the step writes its lines"
if [[ -n "$LOCAL_EXCLUDE_OWNER_SKIP" ]]; then
    printf '%s\n' "$LOCAL_EXCLUDE_OWNER_SKIP"
else
    assert_contains "$LOCAL_EXCLUDE_ROOT/owner-control.log" "skipped local git excludes: git rev-parse failed in $LOCAL_EXCLUDE_OWNER_CONTROL_REPO: fatal: detected dubious ownership" 'local exclude: a repository git refuses is a skip that gives git message'
    if cmp -s "$LOCAL_EXCLUDE_ROOT/owner-control-exclude.before" "$LOCAL_EXCLUDE_OWNER_CONTROL_REPO/.git/info/exclude"; then
        pass 'local exclude: a repository git refuses keeps its exclude file byte-identical'
    else
        fail 'local exclude: a repository git refuses changed its exclude file'
    fi
    for owner_variable in GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS; do
        owner_repo="$LOCAL_EXCLUDE_ROOT/owner-$owner_variable-repo"
        assert_not_contains "$LOCAL_EXCLUDE_ROOT/owner-$owner_variable.log" 'skipped local git excludes' "local exclude: safe.directory in $owner_variable keeps the step from being skipped"
        assert_equal "$(local_exclude_line_count "$owner_repo/.git/info/exclude" '/.specify/')" 1 "local exclude: with safe.directory in $owner_variable the exclude file carries /.specify/ once"
        assert_contains "$LOCAL_EXCLUDE_ROOT/owner-$owner_variable.log" "added /.specify/ to $owner_repo/.git/info/exclude" "local exclude: with safe.directory in $owner_variable the log names the exclude file"
    done
fi

printf '%s\n' 'Given: a git first on PATH that wraps the real one, answers rev-parse --local-env-vars as it is told, and notes whether GIT_FAKE_LISTED reaches each other call'
LOCAL_EXCLUDE_GIT_SHIM="$LOCAL_EXCLUDE_ROOT/git-shim"
LOCAL_EXCLUDE_REAL_GIT="$(command -v git)"
mkdir -p "$LOCAL_EXCLUDE_GIT_SHIM"
cat > "$LOCAL_EXCLUDE_GIT_SHIM/git" <<'EOF'
#!/usr/bin/env bash
# FAKE_GIT_REAL is the real git. `rev-parse --local-env-vars` answers as FAKE_GIT_LIST
# says: fail (status 2 and a message), garbled (a list that names nothing) or extra
# (git's own list and one more name, GIT_FAKE_LISTED). With FAKE_GIT_INIT=fail, `init`
# is refused. Every other call is noted in FAKE_GIT_NOTES, with whether
# GIT_FAKE_LISTED reached it, and passed on.
if [[ "${1:-}" == init && "${FAKE_GIT_INIT:-}" == fail ]]; then
    echo 'fake git: init refused' >&2
    exit 128
fi
if [[ "${1:-}" == rev-parse && "${2:-}" == --local-env-vars ]]; then
    case "${FAKE_GIT_LIST:-}" in
        fail)
            echo 'fake git: no list today' >&2
            exit 2
            ;;
        garbled)
            echo 'GIT_NOT_THE_REPOSITORY'
            exit 0
            ;;
        extra)
            "$FAKE_GIT_REAL" "$@"
            echo 'GIT_FAKE_LISTED'
            exit 0
            ;;
    esac
fi
if [[ -n "${FAKE_GIT_NOTES:-}" ]]; then
    if [[ -v GIT_FAKE_LISTED ]]; then state=present; else state=absent; fi
    printf '%s %s\n' "$state" "$*" >> "$FAKE_GIT_NOTES"
fi
exec "$FAKE_GIT_REAL" "$@"
EOF
chmod 0755 "$LOCAL_EXCLUDE_GIT_SHIM/git"
LOCAL_EXCLUDE_LISTED_REPO="$LOCAL_EXCLUDE_ROOT/shim-listed-repo"
LOCAL_EXCLUDE_LISTED_NOTES="$LOCAL_EXCLUDE_ROOT/shim-listed.notes"
make_local_exclude_repo "$LOCAL_EXCLUDE_LISTED_REPO"
: > "$LOCAL_EXCLUDE_LISTED_NOTES"

printf '%s\n' 'When: bootstrap runs with GIT_FAKE_LISTED set, and that git naming it in its list beside its own'
if GIT_FAKE_LISTED=1 FAKE_GIT_LIST=extra FAKE_GIT_REAL="$LOCAL_EXCLUDE_REAL_GIT" FAKE_GIT_NOTES="$LOCAL_EXCLUDE_LISTED_NOTES" LOCAL_EXCLUDE_PATH_FRONT="$LOCAL_EXCLUDE_GIT_SHIM" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_LISTED_REPO" "$LOCAL_EXCLUDE_ROOT/shim-listed.log"; then
    pass 'local exclude: the bootstrap with a list that names another variable succeeds'
else
    fail 'local exclude: the bootstrap with a list that names another variable succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/shim-listed.log"
fi

printf '%s\n' 'Then: the step and the staging git init run without the variable the list names, which only git can know'
for git_call in 'rev-parse --git-path' 'ls-files' 'check-ignore' 'init -q'; do
    assert_equal "$(local_exclude_shim_seen "$LOCAL_EXCLUDE_LISTED_NOTES" absent "$git_call")" yes "local exclude: git $git_call runs without a variable git lists"
    assert_equal "$(local_exclude_shim_seen "$LOCAL_EXCLUDE_LISTED_NOTES" present "$git_call")" no "local exclude: git $git_call never gets a variable git lists"
done
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_LISTED_REPO/.git/info/exclude" '/.specify/')" 1 'local exclude: the exclude file carries /.specify/ once beside a list that names another variable'

printf '%s\n' 'Given: that git set to fail to list the variables, or to list names without GIT_DIR, and a caller whose GIT_DIR names another repository'
LOCAL_EXCLUDE_NOLIST_SKIP_REPO="$LOCAL_EXCLUDE_ROOT/shim-fail-skip-repo"
LOCAL_EXCLUDE_NOLIST_INIT_REPO="$LOCAL_EXCLUDE_ROOT/shim-fail-init-repo"
LOCAL_EXCLUDE_GARBLED_REPO="$LOCAL_EXCLUDE_ROOT/shim-garbled-repo"
for nolist_repo in "$LOCAL_EXCLUDE_NOLIST_SKIP_REPO" "$LOCAL_EXCLUDE_NOLIST_INIT_REPO" "$LOCAL_EXCLUDE_GARBLED_REPO"; do
    make_local_exclude_repo "$nolist_repo"
    cp "$nolist_repo/.git/info/exclude" "$nolist_repo.exclude.before"
done

printf '%s\n' 'When: bootstrap runs with --skip-init and a failed list, with a failed list and the staging git init, and with --skip-init and a garbled list'
if FAKE_GIT_LIST=fail FAKE_GIT_REAL="$LOCAL_EXCLUDE_REAL_GIT" LOCAL_EXCLUDE_PATH_FRONT="$LOCAL_EXCLUDE_GIT_SHIM" GIT_DIR="$LOCAL_EXCLUDE_OTHER_REPO/.git" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_NOLIST_SKIP_REPO" "$LOCAL_EXCLUDE_ROOT/shim-fail-skip.log" --skip-init; then
    pass 'local exclude: the bootstrap with a failed list and --skip-init exits 0 with the step skipped'
else
    fail 'local exclude: the bootstrap with a failed list and --skip-init exits 0 with the step skipped'
    cat "$LOCAL_EXCLUDE_ROOT/shim-fail-skip.log"
fi
if FAKE_GIT_LIST=fail FAKE_GIT_REAL="$LOCAL_EXCLUDE_REAL_GIT" LOCAL_EXCLUDE_PATH_FRONT="$LOCAL_EXCLUDE_GIT_SHIM" GIT_DIR="$LOCAL_EXCLUDE_OTHER_REPO/.git" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_NOLIST_INIT_REPO" "$LOCAL_EXCLUDE_ROOT/shim-fail-init.log"; then
    fail 'local exclude: a failed list stops the staging git init'
else
    pass 'local exclude: a failed list stops the staging git init'
fi
if FAKE_GIT_LIST=garbled FAKE_GIT_REAL="$LOCAL_EXCLUDE_REAL_GIT" LOCAL_EXCLUDE_PATH_FRONT="$LOCAL_EXCLUDE_GIT_SHIM" GIT_DIR="$LOCAL_EXCLUDE_OTHER_REPO/.git" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_GARBLED_REPO" "$LOCAL_EXCLUDE_ROOT/shim-garbled.log" --skip-init; then
    pass 'local exclude: the bootstrap with a garbled list and --skip-init exits 0 with the step skipped'
else
    fail 'local exclude: the bootstrap with a garbled list and --skip-init exits 0 with the step skipped'
    cat "$LOCAL_EXCLUDE_ROOT/shim-garbled.log"
fi

printf '%s\n' "Then: each fails closed with git's reason, the staging failure is a message and not a traceback, and neither repository's exclude file or index changes"
assert_contains "$LOCAL_EXCLUDE_ROOT/shim-fail-skip.log" "skipped local git excludes: git rev-parse failed in $LOCAL_EXCLUDE_NOLIST_SKIP_REPO: git rev-parse --local-env-vars failed: fake git: no list today" 'local exclude: a failed list is a skip that gives git message'
assert_contains "$LOCAL_EXCLUDE_ROOT/shim-fail-init.log" "Could not create the staging repository " 'local exclude: a failed list stops the staging git init with a message'
assert_contains "$LOCAL_EXCLUDE_ROOT/shim-fail-init.log" "git rev-parse --local-env-vars failed: fake git: no list today" 'local exclude: the staging failure gives git message'
assert_not_contains "$LOCAL_EXCLUDE_ROOT/shim-fail-init.log" 'Traceback' 'local exclude: the staging failure is a message, not a traceback'
assert_contains "$LOCAL_EXCLUDE_ROOT/shim-garbled.log" "skipped local git excludes: git rev-parse failed in $LOCAL_EXCLUDE_GARBLED_REPO: git rev-parse --local-env-vars did not name GIT_DIR" 'local exclude: a list that does not name GIT_DIR is a skip'
for nolist_repo in "$LOCAL_EXCLUDE_NOLIST_SKIP_REPO" "$LOCAL_EXCLUDE_NOLIST_INIT_REPO" "$LOCAL_EXCLUDE_GARBLED_REPO"; do
    if cmp -s "$nolist_repo.exclude.before" "$nolist_repo/.git/info/exclude"; then
        pass "local exclude: the exclude file of ${nolist_repo##*/} is byte-identical"
    else
        fail "local exclude: the exclude file of ${nolist_repo##*/} changed"
    fi
done
if cmp -s "$LOCAL_EXCLUDE_ROOT/other-exclude.before" "$LOCAL_EXCLUDE_OTHER_REPO/.git/info/exclude" \
    && cmp -s "$LOCAL_EXCLUDE_ROOT/other-index.before" "$LOCAL_EXCLUDE_OTHER_REPO/.git/index"; then
    pass "local exclude: with no usable list the other repository's exclude file and index are byte-identical"
else
    fail "local exclude: with no usable list the other repository's exclude file or index changed"
fi

printf '%s\n' 'Given: that git set to refuse the staging git init'
LOCAL_EXCLUDE_INIT_REFUSED_REPO="$LOCAL_EXCLUDE_ROOT/shim-init-refused-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_INIT_REFUSED_REPO"

printf '%s\n' 'When: bootstrap runs there'
if FAKE_GIT_INIT=fail FAKE_GIT_REAL="$LOCAL_EXCLUDE_REAL_GIT" LOCAL_EXCLUDE_PATH_FRONT="$LOCAL_EXCLUDE_GIT_SHIM" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_INIT_REFUSED_REPO" "$LOCAL_EXCLUDE_ROOT/shim-init-refused.log"; then
    fail 'local exclude: a refused staging git init stops the run'
else
    pass 'local exclude: a refused staging git init stops the run'
fi

printf '%s\n' "Then: the run ends with git's own message, not a traceback"
assert_contains "$LOCAL_EXCLUDE_ROOT/shim-init-refused.log" 'Could not create the staging repository ' 'local exclude: a refused staging git init names the staging repository'
assert_contains "$LOCAL_EXCLUDE_ROOT/shim-init-refused.log" '/repo: fake git: init refused' 'local exclude: a refused staging git init gives git stderr'
assert_not_contains "$LOCAL_EXCLUDE_ROOT/shim-init-refused.log" 'Traceback' 'local exclude: a refused staging git init is a message, not a traceback'

printf '%s\n' "Given: a negation !/.specify/ in the exclude file itself, and another in a tracked .gitignore"
LOCAL_EXCLUDE_NEGATED_REPO="$LOCAL_EXCLUDE_ROOT/negated-exclude-repo"
LOCAL_EXCLUDE_NEGATED_FILE="$LOCAL_EXCLUDE_NEGATED_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_NEGATED_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_NEGATED_REPO/.git/info"
printf '%s\n' '# my own rules' '!/.specify/' > "$LOCAL_EXCLUDE_NEGATED_FILE"
cp "$LOCAL_EXCLUDE_NEGATED_FILE" "$LOCAL_EXCLUDE_ROOT/negated-exclude.before"
LOCAL_EXCLUDE_NEGATED_IGNORE_REPO="$LOCAL_EXCLUDE_ROOT/negated-gitignore-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO"
printf '%s\n' '!/.specify/' > "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO/.gitignore"
git_fixture -C "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO" add .gitignore
git_fixture -C "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO" commit -q -m 'keep .specify visible'

printf '%s\n' 'When: bootstrap runs in each'
for negated_repo in "$LOCAL_EXCLUDE_NEGATED_REPO" "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO"; do
    if run_local_exclude_bootstrap "$negated_repo" "$negated_repo.log"; then
        pass "local exclude: the bootstrap with a negation succeeds in ${negated_repo##*/}"
    else
        fail "local exclude: the bootstrap with a negation succeeds in ${negated_repo##*/}"
        cat "$negated_repo.log"
    fi
done

printf '%s\n' 'Then: .specify/ gets no line and stays visible, the log names the negation and where git found it, and the other folders get their lines'
if local_exclude_starts_with "$LOCAL_EXCLUDE_NEGATED_FILE" "$LOCAL_EXCLUDE_ROOT/negated-exclude.before"; then
    pass "local exclude: the user's negation is kept as it was"
else
    fail "local exclude: the user's negation is not kept as it was"
fi
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_NEGATED_FILE" '/.specify/')" 0 'local exclude: no /.specify/ line is added after a negation in the exclude file'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_NEGATED_REPO" .specify/)" 1 'local exclude: .specify/ stays visible as the exclude file negation asks'
assert_contains "$LOCAL_EXCLUDE_NEGATED_REPO.log" 'left .specify/ visible: the negation !/.specify/ at .git/info/exclude:2 decides it' 'local exclude: the log names the negation in the exclude file and its line'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_NEGATED_FILE" '/.claude/')" 1 'local exclude: the other folders still get their lines beside a negation'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO/.git/info/exclude" '/.specify/')" 0 'local exclude: no /.specify/ line is added under a negation in the tracked .gitignore'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO" .specify/)" 1 'local exclude: .specify/ stays visible as the .gitignore negation asks'
assert_contains "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO.log" 'left .specify/ visible: the negation !/.specify/ at .gitignore:1 decides it' 'local exclude: the log names the negation in the .gitignore and its line'
assert_not_contains "$LOCAL_EXCLUDE_NEGATED_IGNORE_REPO.log" 'added /.specify/' 'local exclude: the log never claims a line for a negated folder'

printf '%s\n' 'When: bootstrap runs again in the exclude file negation repository, with --dry-run'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_NEGATED_REPO" "$LOCAL_EXCLUDE_NEGATED_REPO.dry.log" --dry-run; then
    pass 'local exclude: the dry run with a negation succeeds'
else
    fail 'local exclude: the dry run with a negation succeeds'
    cat "$LOCAL_EXCLUDE_NEGATED_REPO.dry.log"
fi

printf '%s\n' 'Then: the dry run says it would leave .specify/ visible, and never that it left it'
assert_contains "$LOCAL_EXCLUDE_NEGATED_REPO.dry.log" 'would leave .specify/ visible: the negation !/.specify/ at .git/info/exclude:2 decides it' 'local exclude: a dry run says it would leave a negated folder visible'
assert_not_contains "$LOCAL_EXCLUDE_NEGATED_REPO.dry.log" 'left .specify/ visible' 'local exclude: a dry run never says it left a negated folder visible'

printf '%s\n' 'Given: a tracked .gitignore holding .specify/* and !.specify/keep.md'
LOCAL_EXCLUDE_PARTIAL_REPO="$LOCAL_EXCLUDE_ROOT/partial-ignore-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_PARTIAL_REPO"
printf '%s\n' '.specify/*' '!.specify/keep.md' > "$LOCAL_EXCLUDE_PARTIAL_REPO/.gitignore"
git_fixture -C "$LOCAL_EXCLUDE_PARTIAL_REPO" add .gitignore
git_fixture -C "$LOCAL_EXCLUDE_PARTIAL_REPO" commit -q -m 'ignore what is in .specify, but keep.md'

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_PARTIAL_REPO" "$LOCAL_EXCLUDE_ROOT/partial-ignore.log"; then
    pass 'local exclude: the bootstrap with .specify/* in the .gitignore succeeds'
else
    fail 'local exclude: the bootstrap with .specify/* in the .gitignore succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/partial-ignore.log"
fi

printf '%s\n' 'Then: git reads .specify/ as ignored by that pattern, so it gets no line, and the other folders do'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_PARTIAL_REPO/.git/info/exclude" '/.specify/')" 0 'local exclude: .specify/* in the .gitignore leaves .specify/ with no line'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_PARTIAL_REPO" .specify/)" 0 'local exclude: .specify/ is ignored through .specify/*'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_PARTIAL_REPO/.git/info/exclude" '/.claude/')" 1 'local exclude: the other folders still get their lines beside .specify/*'

printf '%s\n' 'Given: a copy of the tool whose writer keeps the old bytes, so the lines never reach the file'
LOCAL_EXCLUDE_LOST_WRITE_REPO="$LOCAL_EXCLUDE_ROOT/lost-write-repo"
LOCAL_EXCLUDE_LOST_WRITE_TOOL="$LOCAL_EXCLUDE_ROOT/lost-write-tool/setup-openspeckit"
make_local_exclude_repo "$LOCAL_EXCLUDE_LOST_WRITE_REPO"
mkdir "$LOCAL_EXCLUDE_ROOT/lost-write-tool"
if python3 - "$SETUP_SCRIPT" "$LOCAL_EXCLUDE_LOST_WRITE_TOOL" <<'EOF'
import sys
source, target = sys.argv[1], sys.argv[2]
text = open(source, encoding="utf-8").read()
call = "write_local_exclude(exclude_path, content)"
if text.count(call) != 1:
    sys.exit(f"expected one {call!r} in {source}")
open(target, "w", encoding="utf-8").write(text.replace(call, "write_local_exclude(exclude_path, existing)"))
EOF
then
    pass 'local exclude: the writer of the tool copy is patched'
else
    fail 'local exclude: the writer of the tool copy is patched'
fi

printf '%s\n' 'When: that copy runs on a fresh repository'
if SETUP_SCRIPT="$LOCAL_EXCLUDE_LOST_WRITE_TOOL" run_local_exclude_bootstrap "$LOCAL_EXCLUDE_LOST_WRITE_REPO" "$LOCAL_EXCLUDE_ROOT/lost-write.log"; then
    fail 'local exclude: a write git does not see fails the run'
else
    pass 'local exclude: a write git does not see fails the run'
fi

printf '%s\n' "Then: git is asked again after the write, and its answer is logged"
assert_contains "$LOCAL_EXCLUDE_ROOT/lost-write.log" 'git does not ignore .specify/ after the write: no ignore rule matches' 'local exclude: the check after the write logs git answer for .specify/'
for folder in "${LOCAL_EXCLUDE_FOLDERS[@]:1}"; do
    assert_contains "$LOCAL_EXCLUDE_ROOT/lost-write.log" "git does not ignore $folder/ after the write: no ignore rule matches" "local exclude: the check after the write logs git answer for $folder/ too"
done
assert_contains "$LOCAL_EXCLUDE_ROOT/lost-write.log" "through $LOCAL_EXCLUDE_LOST_WRITE_REPO/.git/info/exclude: git does not ignore them after the write" 'local exclude: the failure names the exclude file'

printf '%s\n' 'Given: an exclude file with /.specify/ behind a leading space, /.agents/ after a U+2028 on its line, and .claude and /.codex in other spellings'
LOCAL_EXCLUDE_SPELLING_REPO="$LOCAL_EXCLUDE_ROOT/spelling-repo"
LOCAL_EXCLUDE_SPELLING_FILE="$LOCAL_EXCLUDE_SPELLING_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_SPELLING_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_SPELLING_REPO/.git/info"
printf ' /.specify/\nx\342\200\250/.agents/\n.claude\n/.codex\n' > "$LOCAL_EXCLUDE_SPELLING_FILE"

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_SPELLING_REPO" "$LOCAL_EXCLUDE_ROOT/spelling.log"; then
    pass 'local exclude: the bootstrap with other spellings succeeds'
else
    fail 'local exclude: the bootstrap with other spellings succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/spelling.log"
fi

printf '%s\n' 'Then: a line git reads as another pattern does not count, and an equivalent pattern gets no duplicate'
for folder in .specify .agents; do
    assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_SPELLING_FILE" "/$folder/")" 1 "local exclude: /$folder/ is added where git reads the existing line as another pattern"
    assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_SPELLING_REPO" "$folder/")" 0 "local exclude: $folder/ is ignored after the run"
done
for folder in .claude .codex; do
    assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_SPELLING_FILE" "/$folder/")" 0 "local exclude: an equivalent pattern for $folder/ gets no duplicate line"
    assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_SPELLING_REPO" "$folder/")" 0 "local exclude: $folder/ stays ignored through its own spelling"
done

printf '%s\n' 'Given: a fresh repository with the stock exclude file, before the run creates any folder'
LOCAL_EXCLUDE_FRESH_DRY_REPO="$LOCAL_EXCLUDE_ROOT/fresh-dry-repo"
LOCAL_EXCLUDE_FRESH_DRY_FILE="$LOCAL_EXCLUDE_FRESH_DRY_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_FRESH_DRY_REPO"
cp -p "$LOCAL_EXCLUDE_FRESH_DRY_FILE" "$LOCAL_EXCLUDE_ROOT/fresh-dry-exclude.before"
LOCAL_EXCLUDE_FRESH_DRY_STAT="$(stat -c '%i %y' "$LOCAL_EXCLUDE_FRESH_DRY_FILE")"

printf '%s\n' 'When: bootstrap runs there with --dry-run'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_FRESH_DRY_REPO" "$LOCAL_EXCLUDE_ROOT/fresh-dry.log" --dry-run; then
    pass 'local exclude: the dry run on a fresh repository succeeds'
else
    fail 'local exclude: the dry run on a fresh repository succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/fresh-dry.log"
fi

printf '%s\n' 'Then: the exclude file is untouched, and the log leaves the folders the run would create to a real run'
if cmp -s "$LOCAL_EXCLUDE_ROOT/fresh-dry-exclude.before" "$LOCAL_EXCLUDE_FRESH_DRY_FILE"; then
    pass 'local exclude: the fresh dry run leaves the exclude file byte-identical'
else
    fail 'local exclude: the fresh dry run changes the exclude file'
fi
assert_equal "$(stat -c '%i %y' "$LOCAL_EXCLUDE_FRESH_DRY_FILE")" "$LOCAL_EXCLUDE_FRESH_DRY_STAT" 'local exclude: the fresh dry run keeps the inode and mtime'
assert_not_contains "$LOCAL_EXCLUDE_ROOT/fresh-dry.log" "unchanged $LOCAL_EXCLUDE_FRESH_DRY_FILE" 'local exclude: the fresh dry run never calls the exclude file unchanged'
assert_contains "$LOCAL_EXCLUDE_ROOT/fresh-dry.log" "folders the run would create are decided by a real run: $LOCAL_EXCLUDE_FRESH_DRY_FILE" 'local exclude: the fresh dry run says a real run decides the folders it creates'

printf '%s\n' 'Given: a repository whose info/ directory is read-only'
LOCAL_EXCLUDE_READONLY_REPO="$LOCAL_EXCLUDE_ROOT/readonly-info-repo"
LOCAL_EXCLUDE_READONLY_FILE="$LOCAL_EXCLUDE_READONLY_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_READONLY_REPO"
cp "$LOCAL_EXCLUDE_READONLY_FILE" "$LOCAL_EXCLUDE_ROOT/readonly-exclude.before"
chmod 0555 "$LOCAL_EXCLUDE_READONLY_REPO/.git/info"
if [[ -w "$LOCAL_EXCLUDE_READONLY_REPO/.git/info" ]]; then
    printf '%s\n' 'SKIP: local exclude: a read-only info/ cannot be shown by a user who can write anywhere'
else
    printf '%s\n' 'When: bootstrap runs there'
    if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_READONLY_REPO" "$LOCAL_EXCLUDE_ROOT/readonly-info.log"; then
        fail 'local exclude: a failed write fails the run'
    else
        pass 'local exclude: a failed write fails the run'
    fi

    printf '%s\n' 'Then: the error names the exclude file, and the file is unchanged'
    assert_contains "$LOCAL_EXCLUDE_ROOT/readonly-info.log" "Could not update $LOCAL_EXCLUDE_READONLY_FILE: " 'local exclude: a failed write names the exclude file'
    assert_not_contains "$LOCAL_EXCLUDE_ROOT/readonly-info.log" 'Traceback' 'local exclude: a failed write is an error, not a traceback'
    if cmp -s "$LOCAL_EXCLUDE_ROOT/readonly-exclude.before" "$LOCAL_EXCLUDE_READONLY_FILE"; then
        pass 'local exclude: a failed write leaves the exclude file unchanged'
    else
        fail 'local exclude: a failed write changed the exclude file'
    fi
fi
chmod 0755 "$LOCAL_EXCLUDE_READONLY_REPO/.git/info"

printf '%s\n' 'Given: a repository whose exclude file is mode 000'
LOCAL_EXCLUDE_UNREADABLE_REPO="$LOCAL_EXCLUDE_ROOT/unreadable-exclude-repo"
LOCAL_EXCLUDE_UNREADABLE_FILE="$LOCAL_EXCLUDE_UNREADABLE_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_UNREADABLE_REPO"
cp "$LOCAL_EXCLUDE_UNREADABLE_FILE" "$LOCAL_EXCLUDE_ROOT/unreadable-exclude.before"
chmod 0000 "$LOCAL_EXCLUDE_UNREADABLE_FILE"
if [[ -r "$LOCAL_EXCLUDE_UNREADABLE_FILE" ]]; then
    printf '%s\n' 'SKIP: local exclude: a mode 000 exclude file cannot be shown by a user who can read anywhere'
else
    printf '%s\n' 'When: bootstrap runs there'
    if LC_ALL=C run_local_exclude_bootstrap "$LOCAL_EXCLUDE_UNREADABLE_REPO" "$LOCAL_EXCLUDE_ROOT/unreadable-exclude.log"; then
        fail 'local exclude: a failed read fails the run'
    else
        pass 'local exclude: a failed read fails the run'
    fi

    printf '%s\n' 'Then: the error names the exclude file, as an error and not a traceback'
    assert_contains "$LOCAL_EXCLUDE_ROOT/unreadable-exclude.log" "Could not update $LOCAL_EXCLUDE_UNREADABLE_FILE: " 'local exclude: a failed read names the exclude file'
    assert_not_contains "$LOCAL_EXCLUDE_ROOT/unreadable-exclude.log" 'Traceback' 'local exclude: a failed read is an error, not a traceback'
fi
chmod 0644 "$LOCAL_EXCLUDE_UNREADABLE_FILE"
if cmp -s "$LOCAL_EXCLUDE_ROOT/unreadable-exclude.before" "$LOCAL_EXCLUDE_UNREADABLE_FILE"; then
    pass 'local exclude: a failed read leaves the exclude file unchanged'
else
    fail 'local exclude: a failed read changed the exclude file'
fi

printf '%s\n' 'Given: an exclude file that is not UTF-8, one with CRLF lines and mode 0640, and one with CRLF lines that already holds the comment line'
LOCAL_EXCLUDE_BYTES_REPO="$LOCAL_EXCLUDE_ROOT/non-utf8-repo"
LOCAL_EXCLUDE_BYTES_FILE="$LOCAL_EXCLUDE_BYTES_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_BYTES_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_BYTES_REPO/.git/info"
printf '\377\376-pattern\n# caf\351\n' > "$LOCAL_EXCLUDE_BYTES_FILE"
cp "$LOCAL_EXCLUDE_BYTES_FILE" "$LOCAL_EXCLUDE_ROOT/non-utf8-exclude.before"
LOCAL_EXCLUDE_CRLF_REPO="$LOCAL_EXCLUDE_ROOT/crlf-repo"
LOCAL_EXCLUDE_CRLF_FILE="$LOCAL_EXCLUDE_CRLF_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_CRLF_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_CRLF_REPO/.git/info"
printf '# my own rules\r\n*.tmp\r\n' > "$LOCAL_EXCLUDE_CRLF_FILE"
# 0640 is neither the 0600 of the temporary file the tool writes nor the 0644 of a
# stock or a new exclude file, so only a tool that sets the mode keeps it.
chmod 0640 "$LOCAL_EXCLUDE_CRLF_FILE"
cp "$LOCAL_EXCLUDE_CRLF_FILE" "$LOCAL_EXCLUDE_ROOT/crlf-exclude.before"
LOCAL_EXCLUDE_CRLF_COMMENT_REPO="$LOCAL_EXCLUDE_ROOT/crlf-comment-repo"
LOCAL_EXCLUDE_CRLF_COMMENT_FILE="$LOCAL_EXCLUDE_CRLF_COMMENT_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_CRLF_COMMENT_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir "$LOCAL_EXCLUDE_CRLF_COMMENT_REPO/.git/info"
printf '# setup-openspeckit: local Speckit and agent folders, untracked here\r\n*.tmp\r\n' > "$LOCAL_EXCLUDE_CRLF_COMMENT_FILE"
cp "$LOCAL_EXCLUDE_CRLF_COMMENT_FILE" "$LOCAL_EXCLUDE_ROOT/crlf-comment-exclude.before"

printf '%s\n' 'When: bootstrap runs in each'
for bytes_repo in "$LOCAL_EXCLUDE_BYTES_REPO" "$LOCAL_EXCLUDE_CRLF_REPO" "$LOCAL_EXCLUDE_CRLF_COMMENT_REPO"; do
    if run_local_exclude_bootstrap "$bytes_repo" "$bytes_repo.log"; then
        pass "local exclude: the bootstrap succeeds in ${bytes_repo##*/}"
    else
        fail "local exclude: the bootstrap succeeds in ${bytes_repo##*/}"
        cat "$bytes_repo.log"
    fi
done

printf '%s\n' 'Then: each keeps its bytes first and gains the lines, and the mode is kept'
if local_exclude_starts_with "$LOCAL_EXCLUDE_BYTES_FILE" "$LOCAL_EXCLUDE_ROOT/non-utf8-exclude.before"; then
    pass 'local exclude: a non-UTF-8 exclude file keeps its bytes'
else
    fail 'local exclude: a non-UTF-8 exclude file does not keep its bytes'
fi
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_BYTES_FILE" '/.specify/')" 1 'local exclude: a non-UTF-8 exclude file gains /.specify/'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_BYTES_REPO" .specify/)" 0 'local exclude: .specify/ is ignored after a non-UTF-8 exclude file'
if local_exclude_starts_with "$LOCAL_EXCLUDE_CRLF_FILE" "$LOCAL_EXCLUDE_ROOT/crlf-exclude.before"; then
    pass 'local exclude: CRLF lines are kept'
else
    fail 'local exclude: CRLF lines are not kept'
fi
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_CRLF_FILE" '/.specify/')" 1 'local exclude: a CRLF exclude file gains /.specify/ on its own line'
assert_mode "$LOCAL_EXCLUDE_CRLF_FILE" 640 'local exclude: the exclude file keeps its mode'
if local_exclude_starts_with "$LOCAL_EXCLUDE_CRLF_COMMENT_FILE" "$LOCAL_EXCLUDE_ROOT/crlf-comment-exclude.before"; then
    pass 'local exclude: a CRLF exclude file with the comment line is kept'
else
    fail 'local exclude: a CRLF exclude file with the comment line is not kept'
fi
assert_equal "$(grep -c '^# setup-openspeckit' "$LOCAL_EXCLUDE_CRLF_COMMENT_FILE" || true)" 1 'local exclude: a CRLF exclude file that holds the comment line gets no second one'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_CRLF_COMMENT_FILE" '/.specify/')" 1 'local exclude: a CRLF exclude file that holds the comment line gains /.specify/'

printf '%s\n' 'Given: a repository whose config git cannot read'
LOCAL_EXCLUDE_BAD_CONFIG_REPO="$LOCAL_EXCLUDE_ROOT/bad-config-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_BAD_CONFIG_REPO"
cp "$LOCAL_EXCLUDE_BAD_CONFIG_REPO/.git/info/exclude" "$LOCAL_EXCLUDE_ROOT/bad-config-exclude.before"
printf '%s\n' '[[[' >> "$LOCAL_EXCLUDE_BAD_CONFIG_REPO/.git/config"

printf '%s\n' 'When: bootstrap runs there'
if LC_ALL=C run_local_exclude_bootstrap "$LOCAL_EXCLUDE_BAD_CONFIG_REPO" "$LOCAL_EXCLUDE_ROOT/bad-config.log"; then
    pass 'local exclude: a failed git rev-parse keeps the exit status 0'
else
    fail 'local exclude: a failed git rev-parse keeps the exit status 0'
    cat "$LOCAL_EXCLUDE_ROOT/bad-config.log"
fi

printf '%s\n' "Then: the skip gives git's own message, not the top-of-work-tree skip"
assert_contains "$LOCAL_EXCLUDE_ROOT/bad-config.log" "skipped local git excludes: git rev-parse failed in $LOCAL_EXCLUDE_BAD_CONFIG_REPO: fatal: bad config line" 'local exclude: a failed git rev-parse logs git stderr'
assert_not_contains "$LOCAL_EXCLUDE_ROOT/bad-config.log" 'is not the top of a git work tree' 'local exclude: a failed git rev-parse is not called a folder outside the top'
if cmp -s "$LOCAL_EXCLUDE_ROOT/bad-config-exclude.before" "$LOCAL_EXCLUDE_BAD_CONFIG_REPO/.git/info/exclude"; then
    pass 'local exclude: a failed git rev-parse writes nothing'
else
    fail 'local exclude: a failed git rev-parse changed the exclude file'
fi

printf '%s\n' 'Given: repositories whose exclude file is a directory, or whose index git cannot read'
LOCAL_EXCLUDE_DIR_EXCLUDE_REPO="$LOCAL_EXCLUDE_ROOT/directory-exclude-repo"
LOCAL_EXCLUDE_BAD_INDEX_REPO="$LOCAL_EXCLUDE_ROOT/bad-index-repo"
make_local_exclude_repo "$LOCAL_EXCLUDE_DIR_EXCLUDE_REPO" --template="$LOCAL_EXCLUDE_EMPTY_TEMPLATE"
mkdir -p "$LOCAL_EXCLUDE_DIR_EXCLUDE_REPO/.git/info/exclude"
make_local_exclude_repo "$LOCAL_EXCLUDE_BAD_INDEX_REPO"
printf '%s' 'not an index' > "$LOCAL_EXCLUDE_BAD_INDEX_REPO/.git/index"

printf '%s\n' 'When: bootstrap runs in each'
if LC_ALL=C run_local_exclude_bootstrap "$LOCAL_EXCLUDE_DIR_EXCLUDE_REPO" "$LOCAL_EXCLUDE_ROOT/directory-exclude.log"; then
    fail 'local exclude: a failed git check-ignore fails the run'
else
    pass 'local exclude: a failed git check-ignore fails the run'
fi
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_BAD_INDEX_REPO" "$LOCAL_EXCLUDE_ROOT/bad-index.log"; then
    fail 'local exclude: a failed git ls-files fails the run'
else
    pass 'local exclude: a failed git ls-files fails the run'
fi

printf '%s\n' 'Then: each error is the failed git call, with git message'
assert_contains "$LOCAL_EXCLUDE_ROOT/directory-exclude.log" "Could not check whether $LOCAL_EXCLUDE_DIR_EXCLUDE_REPO/.specify is ignored: fatal:" 'local exclude: a failed git check-ignore is named with git message'
assert_contains "$LOCAL_EXCLUDE_ROOT/bad-index.log" "Could not list the tracked files under $LOCAL_EXCLUDE_BAD_INDEX_REPO/.specify: " 'local exclude: a failed git ls-files is named with git message'

printf '%s\n' "Given: core.excludesFile ignoring /.codex/ and negating /.claude/"
LOCAL_EXCLUDE_GLOBAL_REPO="$LOCAL_EXCLUDE_ROOT/excludes-file-repo"
LOCAL_EXCLUDE_GLOBAL_FILE="$LOCAL_EXCLUDE_ROOT/user-excludes"
make_local_exclude_repo "$LOCAL_EXCLUDE_GLOBAL_REPO"
printf '%s\n' '/.codex/' '!/.claude/' > "$LOCAL_EXCLUDE_GLOBAL_FILE"
git -C "$LOCAL_EXCLUDE_GLOBAL_REPO" config core.excludesFile "$LOCAL_EXCLUDE_GLOBAL_FILE"

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_GLOBAL_REPO" "$LOCAL_EXCLUDE_ROOT/excludes-file.log"; then
    pass 'local exclude: the bootstrap with core.excludesFile succeeds'
else
    fail 'local exclude: the bootstrap with core.excludesFile succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/excludes-file.log"
fi

printf '%s\n' 'Then: core.excludesFile decides both folders, and .specify/ still gets its line'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_GLOBAL_REPO/.git/info/exclude" '/.codex/')" 0 'local exclude: a folder core.excludesFile ignores gets no line'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_GLOBAL_REPO" .codex/)" 0 'local exclude: .codex/ stays ignored through core.excludesFile'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_GLOBAL_REPO/.git/info/exclude" '/.claude/')" 0 'local exclude: a folder core.excludesFile negates gets no line'
assert_contains "$LOCAL_EXCLUDE_ROOT/excludes-file.log" "left .claude/ visible: the negation !/.claude/ at $LOCAL_EXCLUDE_GLOBAL_FILE:2 decides it" 'local exclude: the log names the negation in core.excludesFile'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_GLOBAL_REPO/.git/info/exclude" '/.specify/')" 1 'local exclude: .specify/ still gets its line beside core.excludesFile'

printf '%s\n' 'Given: the fresh repository after two runs, with a .kiro/ folder made since'
mkdir -p "$LOCAL_EXCLUDE_REPO/.kiro/steering"
printf '%s\n' 'steering note' > "$LOCAL_EXCLUDE_REPO/.kiro/steering/note.md"

printf '%s\n' 'When: bootstrap runs a third time'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_REPO" "$LOCAL_EXCLUDE_ROOT/fresh-third.log"; then
    pass 'local exclude: the third bootstrap succeeds'
else
    fail 'local exclude: the third bootstrap succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/fresh-third.log"
fi

printf '%s\n' 'Then: .kiro/, a folder that was there before this run, gets its line, and the comment and the earlier lines stay once'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_FILE" '/.kiro/')" 1 'local exclude: a pre-existing, wholly untracked .kiro/ gets its line once'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_REPO" .kiro/)" 0 'local exclude: .kiro/ is ignored after the third run'
assert_equal "$(grep -c '^# setup-openspeckit' "$LOCAL_EXCLUDE_FILE" || true)" 1 'local exclude: a later run with a new line adds no second comment'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_FILE" '/.specify/')" 1 'local exclude: after a third run /.specify/ is still there once'

printf '%s\n' 'Given: a three-leg root whose spec leg is the --repo, with .specify/ there'
LOCAL_EXCLUDE_LEG_ROOT="$LOCAL_EXCLUDE_ROOT/leg-root"
make_three_leg_root "$LOCAL_EXCLUDE_LEG_ROOT"
seed_speckit_state "$LOCAL_EXCLUDE_LEG_ROOT/spec"
cp "$LOCAL_EXCLUDE_LEG_ROOT/.git/info/exclude" "$LOCAL_EXCLUDE_ROOT/leg-root-exclude.before"

printf '%s\n' 'When: bootstrap runs with the leg as --repo'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_LEG_ROOT/spec" "$LOCAL_EXCLUDE_ROOT/leg.log" --skip-init --no-skill-links; then
    pass 'local exclude: the bootstrap with a leg as --repo succeeds'
else
    fail 'local exclude: the bootstrap with a leg as --repo succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/leg.log"
fi

printf '%s\n' "Then: the leg's own exclude file gets the line, and the root's is byte-identical"
LOCAL_EXCLUDE_LEG_FILE="$(git -C "$LOCAL_EXCLUDE_LEG_ROOT/spec" rev-parse --git-path info/exclude)"
if [[ "$LOCAL_EXCLUDE_LEG_FILE" != /* ]]; then
    LOCAL_EXCLUDE_LEG_FILE="$LOCAL_EXCLUDE_LEG_ROOT/spec/$LOCAL_EXCLUDE_LEG_FILE"
fi
assert_not_contains "$LOCAL_EXCLUDE_ROOT/leg.log" "added /.specify/ to $LOCAL_EXCLUDE_LEG_ROOT/.git/info/exclude" "local exclude: a leg run never names the root's exclude file"
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_LEG_FILE" '/.specify/')" 1 'local exclude: the leg exclude file carries /.specify/ once'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_LEG_ROOT/spec" .specify/)" 0 'local exclude: .specify/ is ignored in the leg'
if cmp -s "$LOCAL_EXCLUDE_ROOT/leg-root-exclude.before" "$LOCAL_EXCLUDE_LEG_ROOT/.git/info/exclude"; then
    pass "local exclude: a leg run leaves the root's exclude file byte-identical"
else
    fail "local exclude: a leg run changed the root's exclude file"
fi

printf '%s\n' 'Given: the linked worktree run above, and a new untracked file under .specify/ in the main worktree'
mkdir -p "$LOCAL_EXCLUDE_MAIN_REPO/.specify"
printf '%s\n' 'main worktree note' > "$LOCAL_EXCLUDE_MAIN_REPO/.specify/note.md"

printf '%s\n' 'Then: the line the linked worktree run added hides it there too, as every worktree shares the exclude file'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_MAIN_REPO" .specify/)" 0 'local exclude: the common exclude line holds in the main worktree too'
git -C "$LOCAL_EXCLUDE_MAIN_REPO" status --porcelain > "$LOCAL_EXCLUDE_ROOT/main-worktree-status.after"
assert_not_contains "$LOCAL_EXCLUDE_ROOT/main-worktree-status.after" '.specify/' 'local exclude: git status in the main worktree does not list .specify/'

printf '%s\n' 'Given: a repository whose .git is a symlink to its git directory elsewhere'
LOCAL_EXCLUDE_LINKED_GIT_REPO="$LOCAL_EXCLUDE_ROOT/linked-git-repo"
LOCAL_EXCLUDE_LINKED_GIT_DIR="$LOCAL_EXCLUDE_ROOT/linked-git-dir"
make_local_exclude_repo "$LOCAL_EXCLUDE_LINKED_GIT_REPO"
mv "$LOCAL_EXCLUDE_LINKED_GIT_REPO/.git" "$LOCAL_EXCLUDE_LINKED_GIT_DIR"
ln -s "$LOCAL_EXCLUDE_LINKED_GIT_DIR" "$LOCAL_EXCLUDE_LINKED_GIT_REPO/.git"
cp "$LOCAL_EXCLUDE_LINKED_GIT_DIR/info/exclude" "$LOCAL_EXCLUDE_ROOT/linked-git-exclude.before"

printf '%s\n' 'When: bootstrap runs there'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_LINKED_GIT_REPO" "$LOCAL_EXCLUDE_ROOT/linked-git.log"; then
    fail 'local exclude: a symlinked .git is refused'
else
    pass 'local exclude: a symlinked .git is refused'
fi

printf '%s\n' 'Then: the refusal names the symlinked .git, and the exclude file behind it is unchanged'
assert_contains "$LOCAL_EXCLUDE_ROOT/linked-git.log" "Refusing unsafe destination path $LOCAL_EXCLUDE_LINKED_GIT_REPO/.git/info/exclude: symlink parent at $LOCAL_EXCLUDE_LINKED_GIT_REPO/.git" 'local exclude: the symlinked .git refusal names the parent'
if cmp -s "$LOCAL_EXCLUDE_ROOT/linked-git-exclude.before" "$LOCAL_EXCLUDE_LINKED_GIT_DIR/info/exclude"; then
    pass 'local exclude: the exclude file behind a symlinked .git is unchanged'
else
    fail 'local exclude: the exclude file behind a symlinked .git changed'
fi

printf '%s\n' 'Given: a three-leg root with its spec and code legs'
LOCAL_EXCLUDE_THREE_LEG_ROOT="$LOCAL_EXCLUDE_ROOT/three-leg-root"
make_three_leg_root "$LOCAL_EXCLUDE_THREE_LEG_ROOT"

printf '%s\n' 'When: bootstrap runs against the three-leg root'
if run_local_exclude_bootstrap "$LOCAL_EXCLUDE_THREE_LEG_ROOT" "$LOCAL_EXCLUDE_ROOT/three-leg.log" --skip-init --no-skill-links; then
    pass 'local exclude: the three-leg bootstrap succeeds'
else
    fail 'local exclude: the three-leg bootstrap succeeds'
    cat "$LOCAL_EXCLUDE_ROOT/three-leg.log"
fi

printf '%s\n' 'Then: the lines go to the root exclude file, never to a leg'
assert_equal "$(local_exclude_line_count "$LOCAL_EXCLUDE_THREE_LEG_ROOT/.git/info/exclude" '/.specify/')" 1 'local exclude: the three-leg root exclude file carries /.specify/ once'
assert_equal "$(local_exclude_ignore_exit "$LOCAL_EXCLUDE_THREE_LEG_ROOT" .specify/)" 0 'local exclude: .specify/ is ignored in the three-leg root'
for leg in spec code; do
    leg_exclude="$(git -C "$LOCAL_EXCLUDE_THREE_LEG_ROOT/$leg" rev-parse --git-path info/exclude)"
    if [[ "$leg_exclude" != /* ]]; then
        leg_exclude="$LOCAL_EXCLUDE_THREE_LEG_ROOT/$leg/$leg_exclude"
    fi
    if [[ ! -e "$leg_exclude" ]] || ! grep -Eq '^(# setup-openspeckit|/\.)' "$leg_exclude"; then
        pass "local exclude: the $leg leg exclude file gets no line"
    else
        fail "local exclude: the $leg leg exclude file gets no line: $leg_exclude"
    fi
done

export HOME="$FIXTURE_HOME"
export SPECKIT_WORKTREE_TEMPLATE_ROOT="$WORKTREE_TEMPLATE_ROOT"
export OPSX_COMMAND_TEMPLATE_ROOT="$COMMAND_TEMPLATE_ROOT"

if ! python3 "$TEST_DIR/test-task-set-delivery.py"; then
    fail 'task-set delivery preview regression'
fi

# Repository adoption is a source contract, not an installed-image requirement.
# The partial /test mount has runtime fixtures but not the repository root.
if [[ -f "$WORKBENCH_ROOT/devcontainer.test/test-workflow-adoption.py" ]]; then
    if ! python3 "$WORKBENCH_ROOT/devcontainer.test/test-workflow-adoption.py"; then
        fail 'durable source workflow adoption'
    fi
fi

if (( failures == 0 )); then
    printf '%s\n' 'GREEN: OpenSpec bootstrap regression test passed'
else
    printf 'RED: %d assertion(s) failed\n' "$failures"
    exit 1
fi
