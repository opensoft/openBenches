#!/usr/bin/env bash
set -eo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
mkdir -p "$test_root/scripts/lib" "$test_root/config" "$test_root/devBenches"
cp "$repo_root/scripts/interactive-setup.sh" "$test_root/scripts/"
cp "$repo_root/scripts/"{setup-components.py,setup_prompts.py} "$test_root/scripts/"
cp "$repo_root/bootstrap.sh" "$test_root/"
cp "$repo_root/scripts/lib/"{tools-container.sh,setup-status-loader.sh,setup-terminal.sh,setup-prerequisites.sh,setup-prompts.sh,docker-prerequisite.sh} "$test_root/scripts/lib/"
cp "$repo_root/scripts/lib/image-names.sh" "$test_root/scripts/lib/"
printf '%s\n' '{"benches":{"testBench":{"path":"devBenches/testBench","url":"git@github.com:opensoft/testBench.git"}}}' > "$test_root/config/bench-config.json"
source "$test_root/scripts/interactive-setup.sh"
bench_runtime_status[testBench]=installed

bench_dir="$test_root/devBenches/testBench"
git init -q "$bench_dir"
git -C "$bench_dir" remote add origin https://github.com/opensoft/testBench.git
mkdir "$bench_dir/.devcontainer"

assert_status() {
    local expected="$1" label="$2" actual
    actual="$(check_component_status bench_testBench)"
    if [[ "$actual" != "$expected" ]]; then
        printf 'FAIL: %s: expected %s, got %s\n' "$label" "$expected" "$actual" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$label"
}

for remote in \
    https://github.com/opensoft/testBench.git \
    https://github.com/opensoft/testBench \
    git@github.com:opensoft/testBench.git \
    git@github.com:opensoft/testBench \
    ssh://git@github.com/opensoft/testBench.git \
    ssh://git@github.com/opensoft/testBench \
    https://github.com/OpenSoft/TestBench.git/; do
    git -C "$bench_dir" remote set-url origin "$remote"
    assert_status installed "equivalent GitHub remote: $remote"
done

for remote in https://github.com/other/testBench.git https://example.com/opensoft/testBench.git; do
    git -C "$bench_dir" remote set-url origin "$remote"
    assert_status 'needs check' "reject different repository: $remote"
    [[ "$(check_component_status bench_testBench --detail)" == $'needs check\tGit origin does not match the expected bench repository.' ]]
done

git -C "$bench_dir" remote set-url origin https://github.com/opensoft/testBench.git
mv "$bench_dir/.git" "$test_root/bench-git-dir"
printf 'gitdir: ../../bench-git-dir\n' > "$bench_dir/.git"
assert_status installed 'gitfile checkout (submodule layout)'
bench_runtime_status[testBench]='needs setup'
assert_status 'needs setup' 'cloned source without an installed image is not installed'
bench_runtime_status[testBench]='needs check'
assert_status 'needs check' 'unknown Docker inventory is not reported as installed'
[[ "$(check_component_status bench_testBench --detail)" == $'needs check\tCould not verify the bench checkout or Docker inventory.' ]]
bench_runtime_status[testBench]=installed
mv "$bench_dir/.devcontainer" "$test_root/bench-infrastructure"
assert_status 'needs setup' 'checkout without bench infrastructure needs setup'
mv "$test_root/bench-infrastructure" "$bench_dir/.devcontainer"
printf 'gitdir: ../../missing-git-dir\n' > "$bench_dir/.git"
assert_status 'not installed' 'invalid gitfile is not a checkout'
rm "$bench_dir/.git"
git init -q "$test_root"
git -C "$test_root" remote add origin https://github.com/opensoft/testBench.git
assert_status 'not installed' 'placeholder inside parent checkout is not a bench checkout'

# Exercise the real footer without touching the workstation or running discovery.
(
    init_components --loading
    bench_items=(testBench)
    CURRENT_SECTION=0
    current_selection=0
    component_description[bench_testBench]=testBench
    component_status[bench_testBench]='needs check'
    requirement_detail[bench_testBench]='Git origin does not match the expected bench repository.'
    for setup_ui_width in 36 80; do
        footer="$(draw_setup_footer)"
        [[ "$footer" == *'Selection blocked. R refreshes.'* && "$footer" == *'Space Blocked'* ]]
        [[ "$footer" == *'Git origin does not match'* ]]
        legend="$(SILVER_MUTED='' NC='' draw_setup_legend)"
        for label in '✓ Ready' '⚠ Needs attention' '✗ Not ready' '… Checking' '· Optional' \
                     '[ ] No change' '[✓] Change selected' '[X] Remove selected' '▶ Focus'; do
            [[ "$legend" == *"$label"* ]]
        done
        while IFS= read -r line; do (( ${#line} <= setup_ui_width )); done <<< "$legend"
    done
    component_status[bench_testBench]='needs setup'
    footer="$(draw_setup_footer)"
    [[ "$footer" == *'Space Select'* && "$footer" != *'Selection blocked'* && "$footer" != *'Git origin'* ]]
    CURRENT_SECTION=3
    legend="$(draw_setup_legend)"
    [[ "$legend" == *'! Needs attention'* && "$legend" == *'› Focus'* && "$legend" != *'Plan:'* ]]
)
printf 'PASS: setup legend, responsive wrapping, and focused selection guidance\n'
