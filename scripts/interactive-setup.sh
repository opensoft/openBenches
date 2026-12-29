#!/usr/bin/env bash

# Interactive Setup UI for workBenches
# Provides keyboard-driven selection interface for installing components

# Setup logging
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/image-names.sh"
source "$SCRIPT_DIR/lib/setup-prerequisites.sh"
source "$SCRIPT_DIR/lib/setup-status-loader.sh"
source "$SCRIPT_DIR/lib/setup-terminal.sh"
source "$SCRIPT_DIR/../bootstrap.sh"
setup_version="$(workbenches_version)"
LOG_DIR="$SCRIPT_DIR/../logs"
mkdir -p "$LOG_DIR"
LOG_FILE="${WORKBENCHES_SETUP_LOG_FILE:-$LOG_DIR/setup-$(date +%Y%m%d-%H%M%S).log}"

# Logging function
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"
}

is_wsl_windows() {
    [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/version 2>/dev/null
}

run_windows_powershell() {
    local command="$1"
    if command -v powershell.exe >/dev/null 2>&1; then
        powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$command" | tr -d '\r'
    elif command -v pwsh.exe >/dev/null 2>&1; then
        pwsh.exe -NoProfile -ExecutionPolicy Bypass -Command "$command" | tr -d '\r'
    else
        return 127
    fi
}

ps_quote() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"
}

windows_file_exists() {
    local path="$1"
    run_windows_powershell "if (Test-Path -LiteralPath $(ps_quote "$path")) { 'yes' } else { 'no' }" 2>/dev/null | grep -q '^yes$'
}

windows_env_file_exists() {
    local env_name="$1"
    local suffix="$2"
    run_windows_powershell "\$base = [Environment]::GetEnvironmentVariable($(ps_quote "$env_name")); if (\$base -and (Test-Path -LiteralPath (Join-Path \$base $(ps_quote "$suffix")))) { 'yes' } else { 'no' }" 2>/dev/null | grep -q '^yes$'
}

windows_command_exists() {
    local command="$1"
    run_windows_powershell "if (Get-Command $(ps_quote "$command") -ErrorAction SilentlyContinue) { 'yes' } else { 'no' }" 2>/dev/null | grep -q '^yes$'
}

# Log script start
log "=== Setup script started ==="
log "Version: $setup_version"
log "User: $USER"
log "PWD: $PWD"
log "Shell: $SHELL"
if [ -n "$WSL_DISTRO_NAME" ]; then
    log "WSL Distro: $WSL_DISTRO_NAME"
fi

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
LOADING_COLOR='\033[38;5;220m\033[5m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m' # No Color
BOLD='\033[1m'
DIM='\033[2m'

# Neutral chrome leaves the component columns' existing colors untouched.
SILVER='\033[38;5;252m'
SILVER_MUTED='\033[38;5;245m'
SILVER_EDGE='\033[38;5;239m'
SILVER_FOCUS='\033[48;5;235m\033[38;5;255m'
setup_ui_width=87
setup_ui_painted=false
setup_ui_frame_columns=0
declare -a setup_ui_previous_lines=()

setup_ui_rule() {
    local rule
    printf -v rule '%*s' "$1" ''
    printf '%s' "${rule// /─}"
}

setup_ui_pair() {
    local left="$1" right="$2" width="$3" gap
    right="${right:0:$((width - 1))}"
    left="${left:0:$((width - ${#right} - 1))}"
    gap=$((width - ${#left} - ${#right}))
    printf '%s%*s%s' "$left" "$gap" '' "$right"
}

setup_requirement_counts() {
    requirements_ready=0
    requirements_total=0
    local key
    for key in "${requirement_items[@]}"; do
        case "$key" in vault|workbenches_account|ai_accounts) continue ;; esac
        requirements_total=$((requirements_total + 1))
        [[ "${component_status[$key]}" != up ]] || requirements_ready=$((requirements_ready + 1))
    done
}

setup_panel_top() {
    local label="$1" right="${2:-}" line
    line="$(setup_ui_pair "$label" "$right" "$((setup_ui_width - 6))")"
    printf '%b╭─ %b%s%b ─╮%b\n' "$SILVER_EDGE" "$SILVER" "$line" "$SILVER_EDGE" "$NC"
}

setup_panel_bottom() {
    printf '%b╰%s╯%b\n' "$SILVER_EDGE" "$(setup_ui_rule "$((setup_ui_width - 2))")" "$NC"
}

draw_requirements_summary() {
    setup_requirement_counts
    local title="REQUIREMENTS · $requirements_ready/$requirements_total ready"
    [[ "$status_checks_running" != true ]] || title="REQUIREMENTS · Loading…"
    setup_panel_top "$title" 'P Manage'
    local key label action color plain='' styled='' separator='' width=$((setup_ui_width - 4))
    for key in "${requirement_items[@]}"; do
        case "$key" in workbenches_account|ai_accounts) continue ;; esac
        label="${component_description[$key]} $(setup_status_label "${component_status[$key]}")"
        if [[ "$key" == vault && "${component_status[$key]}" != loading ]]; then
            action="$(workbenches_requirement_action vault "${component_status[vault]}" "${component_status[workbenches_account]}")"
            if [[ "$action" == Loading ]]; then label+=" · Loading…"; else label+=" [V $action]"; fi
        fi
        color="$GREEN"
        [[ "${component_status[$key]}" == up ]] || color="$YELLOW"
        [[ "${component_status[$key]}" != loading ]] || color="$LOADING_COLOR"
        # Wrap between services, preserving Vault's action even in narrow terminals.
        separator=''
        [[ -z "$plain" ]] || separator='   '
        if (( ${#plain} + ${#separator} + ${#label} > width )); then
            printf '%b│%b %b%*s %b│%b\n' "$SILVER_EDGE" "$NC" "$styled" "$((width - ${#plain}))" '' "$SILVER_EDGE" "$NC"
            plain=''; styled=''; separator=''
        fi
        plain+="$separator$label"
        styled+="$separator${color}${label}${NC}"
    done
    printf '%b│%b %b%*s %b│%b\n' "$SILVER_EDGE" "$NC" "$styled" "$((width - ${#plain}))" '' "$SILVER_EDGE" "$NC"
    setup_panel_bottom
    [[ -z "$requirements_notice" ]] || printf '\n%b%s%b\n' "$YELLOW" "${requirements_notice:0:$setup_ui_width}" "$NC"
}

setup_status_label() {
    case "$1" in
        loading) printf 'Loading…' ;;
        up) printf 'Up' ;;
        down) printf 'Down' ;;
        installed|ready) printf 'Ready' ;;
        configured) printf 'Configured' ;;
        missing) printf 'Missing' ;;
        access_required) printf 'Access required' ;;
        needs_config) printf 'Needs configuration' ;;
        'snapshot recoverable') printf 'Recovery available' ;;
        'snapshot preserved') printf 'Recovered (preserved)' ;;
        'snapshot protected') printf 'Snapshot protected' ;;
        'snapshot missing') printf 'Migration files missing' ;;
        'snapshot verified') printf 'Verified (protected)' ;;
        'snapshot unverified') printf 'Snapshot not verified' ;;
        optional|'not configured') printf 'Not configured' ;;
        *) printf '%s' "$1" ;;
    esac
}

# A fresh bench can build its image chain before its launch check. Keep this
# below the workstation acceptance test's one-hour budget for the apply step.
readonly BENCH_BUILD_TIMEOUT_SECONDS=3000

# Spinner for long operations
show_spinner() {
    local pid=$1
    local message="$2"
    local timeout=${3:-300}  # Default 5 minute timeout
    local spinner="⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
    local i=0
    local started=$SECONDS elapsed timeout_message
    if [[ "${4:-}" == build ]]; then
        printf "  Build log: %s\n  Follow live: tail -f %q\n" "$LOG_FILE" "$LOG_FILE"
    fi

    while kill -0 "$pid" 2>/dev/null; do
        elapsed=$((SECONDS - started))
        if (( elapsed >= timeout )); then
            timeout_message="Setup operation timed out after ${timeout}s: $message"
            kill -9 "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            log "$timeout_message"
            printf '\r  %b✗ %s%b\n' "$RED" "$timeout_message" "$NC"
            return 124
        fi
        i=$(( (i+1) % 10 ))
        printf '\r  %b%s%b %s (%ss elapsed)' "$YELLOW" "${spinner:$i:1}" "$NC" "$message" "$elapsed"
        sleep 0.1
    done

    # Wait for process to fully complete and get exit status
    wait "$pid" 2>/dev/null
    local exit_status=$?
    printf "\r"
    return $exit_status
}

# Cursor control
CURSOR_UP='\033[1A'
CURSOR_DOWN='\033[1B'
CLEAR_LINE='\033[2K'
SAVE_CURSOR='\033[s'
RESTORE_CURSOR='\033[u'
HIDE_CURSOR='\033[?25l'
SHOW_CURSOR='\033[?25h'

# Track component states
declare -A component_checked
declare -A component_status
declare -A component_description
declare -A component_action  # Empty means keep; otherwise install/update/uninstall.
declare -A bench_runtime_status
declare -a component_order

# Current selection
current_selection=0
current_block=0

# Sections: 0=Benches, 1=AI Assistants, 2=Tools, 3=Requirements, 4=Profiles
CURRENT_SECTION=0  # Requirements has a separate page for narrow terminals.
requirements_notice=""
requirements_return_section=0
requirements_return_selection=0
profiles_return_section=0
profiles_return_selection=0
profiles_summary='Personal identity, GitHub, and company accounts'
profile_items=(personal_profiles workbenches_account ai_accounts)
declare -a bench_items
declare -a ai_items
declare -a tool_items
declare -a requirement_items
declare -A requirement_detail
setup_os_label=""
declare -A bench_status
declare -A ai_status
declare -A tool_status

# Initialize component data
init_components() {
    log "Initializing components..."
    # Load benches from config if available
    local script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local config_file="$script_dir/../config/bench-config.json"
    log "Config file: $config_file"

    if [[ "${1:-}" != --loading && -f "$config_file" ]]; then
        # Get bench names from config
        while IFS= read -r bench_name; do
            bench_items+=("$bench_name")
            component_checked["bench_$bench_name"]=false
            component_description["bench_$bench_name"]="$bench_name"
        done < <(jq -r '.benches | keys[]' "$config_file" 2>/dev/null)
    fi

    # If no benches found, add some defaults
    if [[ "${1:-}" == --loading ]]; then
        bench_items=(loading)
        component_checked[bench_loading]=false
        component_description[bench_loading]="Loading benches"
    elif [ ${#bench_items[@]} -eq 0 ]; then
        bench_items=("flutterBench" "javaBench" "dotNetBench" "pyBench")
        for bench in "${bench_items[@]}"; do
            component_checked["bench_$bench"]=false
            component_description["bench_$bench"]="$bench"
        done
    fi

    # AI Assistants (CLIs + spec tools)
    ai_items=(
        "claude_cli"
        "copilot_cli"
        "codex_cli"
        "antigravity_cli"
        "opencode_cli"
        "pi_cli"
        "separator1"
        "spec_kit"
        "openspec"
    )

    # Initialize AI items
    component_checked["claude_cli"]=false
    component_description["claude_cli"]="Claude Code CLI"

    component_checked["copilot_cli"]=false
    component_description["copilot_cli"]="GitHub Copilot CLI"

    component_checked["codex_cli"]=false
    component_description["codex_cli"]="Codex CLI"

    component_checked["antigravity_cli"]=false
    component_description["antigravity_cli"]="Antigravity CLI"

    component_checked["opencode_cli"]=false
    component_description["opencode_cli"]="OpenCode CLI"

    component_checked["pi_cli"]=false
    component_description["pi_cli"]="Pi Coding Agent"

    component_checked["spec_kit"]=false
    component_description["spec_kit"]="spec-kit"

    component_checked["openspec"]=false
    component_description["openspec"]="OpenSpec"

    # Tools
    tool_items=(
        "vscode"
        "warp"
        "wave"
    )
    if is_wsl_windows; then
        tool_items+=(opencode_desktop)
        component_checked[opencode_desktop]=false
        component_description[opencode_desktop]="OpenCode Desktop"
    fi
    tool_items+=(amnezia_vpn 0dcloud_vpn host_shell workspace_repo)

    # Initialize tool items
    component_checked["vscode"]=false
    component_description["vscode"]="VS Code"

    component_checked["warp"]=false
    component_description["warp"]="Warp Terminal"

    component_checked["wave"]=false
    component_description["wave"]="Wave Terminal"

    component_checked["amnezia_vpn"]=false
    component_description["amnezia_vpn"]="AmneziaVPN"

    component_checked["0dcloud_vpn"]=false
    component_description["0dcloud_vpn"]="0dcloud VPN"
    for item in host_shell workspace_repo ai_accounts; do
        component_checked[$item]=false
    done
    component_description[host_shell]="Shell setup"
    component_description[workspace_repo]="Org workspace"
    component_description[ai_accounts]="AI accounts"
    component_description[workbenches_account]="openBenches account"
    component_checked[workbenches_account]=false
    component_description[docker]=Docker
    component_description[setup_tools]=Tools
    component_description[vault]=Vault
    component_description[wsl]="WSL 2"
    component_description[personal_profiles]='Personal & companies'
    component_description[workbenches_account]='Workstation account'
    component_status[personal_profiles]=optional
    requirement_items=(docker setup_tools vault)
    if is_wsl_windows; then requirement_items=(wsl "${requirement_items[@]}"); fi
}

load_requirements() {
    local key label state detail
    setup_os_label="$(workbenches_setup_os)"
    while IFS=$'\t' read -r key label state detail; do
        component_description[$key]="$label"
        component_status[$key]="$state"
        requirement_detail[$key]="$detail"
        component_checked[$key]=false
    done < <(workbenches_requirement_rows)
    component_status[workbenches_account]="$(python3 "$SCRIPT_DIR/setup-workbenches-account.py" --status)"
    requirement_detail[workbenches_account]='Organization sign-in. AI and vault access are managed separately.'
    component_status[ai_accounts]="$(check_component_status ai_accounts)"
    requirement_detail[ai_accounts]='Sign in, restore assistant profiles, or recover credentials from a vault.'
}

draw_requirements() {
    setup_requirement_counts
    printf '%bREQUIREMENTS%b\n\n' "$SILVER" "$NC"
    setup_panel_top 'REQUIRED SOFTWARE' "$requirements_ready/$requirements_total ready"
    local item
    for item in "${requirement_items[@]}"; do
        case "$item" in vault|workbenches_account|ai_accounts) continue ;; esac
        draw_requirement_item "$item" required
    done
    setup_panel_bottom
    printf '\n'
    setup_panel_top 'OPTIONAL VAULT' 'G Profiles'
    for item in vault; do
        draw_requirement_item "$item" optional
    done
    setup_panel_bottom
    if [[ -n "${WSL_DISTRO_NAME:-}" ]]; then
        printf '\nS Windows Docker SSH (optional)\n'
    fi
    [[ -z "$requirements_notice" ]] || printf '\n%b%s%b\n' "$YELLOW" "${requirements_notice:0:$setup_ui_width}" "$NC"
}

# Cached profile summary only: rendering never reads files or probes accounts.
draw_profiles() {
    local line item width=$((setup_ui_width - 4))
    printf '%bPROFILES%b\n\n' "$SILVER" "$NC"
    setup_panel_top 'PERSONAL & COMPANY IDENTITIES' 'Now or later'
    while IFS= read -r line; do
        while [[ -n "$line" ]]; do
            printf '%b│%b %-*s %b│%b\n' "$SILVER_EDGE" "$NC" "$width" "${line:0:$width}" "$SILVER_EDGE" "$NC"
            line="${line:$width}"
        done
    done <<< "$profiles_summary"
    setup_panel_bottom
    printf '\n'
    for item in "${!profile_items[@]}"; do
        line="${component_description[${profile_items[$item]}]}"
        [[ "$item" != "$current_selection" ]] || line="› $line"
        printf '  %s\n' "$line"
    done
    printf '\nCompany, GitHub, and AI access\nare authorized separately.\n'
    [[ -z "$requirements_notice" ]] || printf '%s\n' "${requirements_notice:0:$setup_ui_width}"
}

activate_profile() {
    local item="${profile_items[$current_selection]}" result=0
    if ! setup_required_ready; then
        requirements_notice='Resolve Requirements before opening profile actions.'
        return 0
    fi
    stop_status_loader
    printf '%b\033[%d;1H' "$SHOW_CURSOR" "$(( ${#setup_ui_previous_lines[@]} + 1 ))"
    setup_ui_painted=false
    trap ':' INT
    case "$item" in
        personal_profiles) python3 "$SCRIPT_DIR/setup-profiles.py" || result=$? ;;
        workbenches_account) python3 "$SCRIPT_DIR/setup-workbenches-account.py" || result=$? ;;
        ai_accounts) configure_selected_accounts || result=$? ;;
    esac
    trap 'echo -e "${SHOW_CURSOR}"; exit 130' INT
    case "$result" in
        0) requirements_notice='Profile action completed.' ;;
        130) requirements_notice='Profile action cancelled; saved profiles kept.' ;;
        143) exit 143 ;;
        *) requirements_notice='Profile action needs attention. Open it to retry.' ;;
    esac
    profiles_summary="$(python3 "$SCRIPT_DIR/setup-profiles.py" --summary 2>/dev/null)" || profiles_summary='Profile metadata needs attention.'
    refresh_component_statuses
}

# Service buttons act immediately; installation selections remain untouched.
activate_requirement() {
    local key=$1 action result=0
    if [[ "${component_status[$key]}" == loading || ( "$key" == vault && "${component_status[workbenches_account]}" == loading ) ]]; then
        requirements_notice='Checks are still loading. Q quits.'
        draw_ui
        return 0
    fi
    stop_status_loader
    action="$(workbenches_requirement_action "$key" "${component_status[$key]}" "${component_status[workbenches_account]}")"
    requirements_notice=''
    # Interactive helpers can write anywhere on screen. Repaint once on return.
    if [[ "$action" != Check ]]; then
        # A partial update leaves the cursor on whichever row changed last.
        # Put prompts below the TUI before handing the terminal to a helper.
        printf '%b\033[%d;1H' "$SHOW_CURSOR" "$(( ${#setup_ui_previous_lines[@]} + 1 ))"
        setup_ui_painted=false
    fi
    case "$action" in
        Connect|'Sign out')
            # Canceling the browser approval returns to the TUI, rather than
            # canceling an unrelated component installation plan.
            trap ':' INT
            if [[ "$action" == Connect ]]; then
                python3 "$SCRIPT_DIR/setup-workbenches-account.py" || result=$?
            else
                python3 "$SCRIPT_DIR/setup-workbenches-account.py" --logout || result=$?
            fi
            trap 'echo -e "${SHOW_CURSOR}"; exit 130' INT
            case "$result" in
                0) component_checked[workbenches_account]=false; component_action[workbenches_account]='' ;;
                130) requirements_notice='Connection cancelled.' ;;
                143) exit 143 ;;
                *) requirements_notice='Connection needs attention. Select Connect to retry.' ;;
            esac ;;
        Check) ;;
        *)
            if [[ "$key" == docker ]]; then
                ensure_docker "--${action,,}" && ensure_workstation_requirements || result=$?
            elif [[ "$key" == vault ]]; then
                ensure_workstation_requirements && workbenches_vault_start || result=$?
            else
                ensure_workstation_requirements || result=$?
            fi
            setup_propagate_cancel "$result"
            case "$result" in
                0) ;;
                75) requirements_notice='Open a new shell in this Ubuntu distro and rerun ./setup.sh to use Docker access.' ;;
                *) requirements_notice="$action failed. Check Docker access and try again." ;;
            esac ;;
    esac
    refresh_component_statuses
    draw_ui
    return 0
}

draw_requirement_item() {
    local item="$1" kind="$2" marker=' ' icon='✓' color="$GREEN" surface="$SILVER"
    local status detail line action width=$((setup_ui_width - 4))
    status="$(setup_status_label "${component_status[$item]}")"
    if [[ "$kind" == optional && "$item" != vault ]]; then
        icon='[ ]'; color="$SILVER_MUTED"
        case "${component_status[$item]}" in
            configured|installed) status='Connected'; color="$GREEN" ;;
            'signed in') status='Signed in'; color="$GREEN" ;;
            *) status='Not connected' ;;
        esac
        if [[ "${component_checked[$item]}" == true ]]; then
            icon='[✓]'; status='Selected'; color="$GREEN"
        fi
    elif [[ "${component_status[$item]}" == loading ]]; then
        icon='…'; color="$LOADING_COLOR"
    elif [[ "${component_status[$item]}" != up ]]; then
        icon='!'; color="$YELLOW"
    fi
    case "$item" in
        docker|wsl|setup_tools|vault)
            action="$(workbenches_requirement_action "$item" "${component_status[$item]}" "${component_status[workbenches_account]}")"
            if [[ "$item" == vault && "${component_status[$item]}" == up ]]; then
                if [[ "${component_status[workbenches_account]}" == 'signed in' ]]; then status+=' · Signed in'; else status+=' · Signed out'; fi
            fi
            [[ "${component_status[$item]}" == loading ]] || status+="  [$action]" ;;
    esac
    if [[ "$item" == "${requirement_items[$current_selection]}" ]]; then
        marker='›'; surface="$SILVER_FOCUS"
    fi
    line="$(setup_ui_pair "${component_description[$item]}" "$status" "$((width - ${#icon} - 3))")"
    printf '%b│%b %b%s %b%s%b %s %b%b│%b\n' "$SILVER_EDGE" "$NC" "$surface" "$marker" "$color" "$icon" "$surface" "$line" "$NC" "$SILVER_EDGE" "$NC"
    detail="${requirement_detail[$item]}"
    # Only the focused row needs its explanation; avoid repeated paragraphs.
    if [[ "$marker" == '›' ]]; then
        while [[ -n "$detail" ]]; do
            line="${detail:0:$((width - 4))}"
            if (( ${#detail} > width - 4 )) && [[ "$line" == *' '* ]]; then
                line="${line% *}"
            fi
            detail="${detail:${#line}}"
            detail="${detail# }"
            printf '%b│%b     %b%-*s %b│%b\n' "$SILVER_EDGE" "$NC" "$SILVER_MUTED" "$((width - 4))" "$line" "$SILVER_EDGE" "$NC"
        done
    fi
}

# Compare GitHub repository identities across HTTPS and SSH clone URLs.
normalize_bench_remote() {
    local url="$1"
    case "${url,,}" in
        https://github.com/*|ssh://git@github.com/*|git@github.com:*)
            url="${url,,}"
            case "$url" in
                https://github.com/*) url="${url#https://github.com/}" ;;
                ssh://git@github.com/*) url="${url#ssh://git@github.com/}" ;;
                git@github.com:*) url="${url#git@github.com:}" ;;
            esac
            url="${url%/}"
            printf 'github.com/%s\n' "${url%.git}"
            ;;
        *) printf '%s\n' "$url" ;;
    esac
}

component_binary_present() {
    [[ "$(python3 "$SCRIPT_DIR/setup-components.py" tool-status "$1")" == installed ]]
}

# Check current installation status
check_component_status() {
    local component="$1"
    log "Checking status: $component"
    if [[ -n "${host_tool_status[$component]:-}" ]] && { ! is_wsl_windows || [[ ! "$component" =~ ^(vscode|warp|wave|amnezia_vpn|0dcloud_vpn)$ ]]; }; then
        printf '%s\n' "${host_tool_status[$component]}"; return
    fi

    case "$component" in
        host_shell)
            if [[ -f "$HOME/.zshrc" ]] && cmp -s "$HOME/.zshrc" "$SCRIPT_DIR/../config/shell/zshrc"; then echo configured; else echo optional; fi
            ;;
        workspace_repo)
            [[ -f "${AGENT_PROTOCOL_ROOT:-$HOME/.agents}/workspace.yaml" ]] && echo configured || echo optional
            ;;
        ai_accounts)
            if compgen -G "${XDG_CONFIG_HOME:-$HOME/.config}/workbenches/*-profiles.json" >/dev/null; then echo configured; else echo optional; fi
            ;;
        claude_cli)
            if component_binary_present claude_cli; then
                # Check if credentials exist
                if python3 "$SCRIPT_DIR/profile_credentials.py" status claude; then
                    echo "installed"
                else
                    echo "needs creds"
                fi
            else
                echo "not installed"
            fi
            ;;
        copilot_cli)
            if component_binary_present copilot_cli; then
                echo "installed"
            else
                echo "not installed"
            fi
            ;;
        codex_cli)
            if component_binary_present codex_cli; then
                # Check if authenticated (auth.json or API key)
                if python3 "$SCRIPT_DIR/profile_credentials.py" status codex; then
                    echo "installed"
                else
                    echo "needs creds"
                fi
            else
                echo "not installed"
            fi
            ;;
        antigravity_cli)
            if component_binary_present antigravity_cli; then
                echo "installed"
            else
                echo "not installed"
            fi
            ;;
        opencode_cli)
            if component_binary_present opencode_cli; then
                if python3 "$SCRIPT_DIR/profile_credentials.py" status omniroute; then
                    echo "installed"
                else
                    echo "needs creds"
                fi
            else
                echo "not installed"
            fi
            ;;
        pi_cli)
            if component_binary_present pi_cli; then
                if python3 "$SCRIPT_DIR/profile_credentials.py" status pi; then
                    echo "installed"
                else
                    echo "needs creds"
                fi
            else
                echo "not installed"
            fi
            ;;
        spec_kit)
            python3 "$SCRIPT_DIR/setup-components.py" tool-status spec_kit
            ;;
        openspec)
            python3 "$SCRIPT_DIR/setup-components.py" tool-status openspec
            ;;
        vscode)
            # Check for VS Code - on WSL, check for Windows version
            if is_wsl_windows; then
                # WSL: Check for Windows VS Code and WSL extension
                if windows_file_exists "C:\\Program Files\\Microsoft VS Code\\Code.exe" ||
                   windows_env_file_exists "LOCALAPPDATA" "Programs\\Microsoft VS Code\\Code.exe"; then
                    # VS Code is installed, check for WSL extension by checking vscode-server directory
                    if [ -d "$HOME/.vscode-server" ]; then
                        # Check if Dev Containers extension is installed on Windows side
                        local windows_user=$(run_windows_powershell "[Environment]::UserName" 2>/dev/null)
                        local windows_ext_file="/mnt/c/Users/$windows_user/.vscode/extensions/extensions.json"

                        if [ -f "$windows_ext_file" ] && grep -q "ms-vscode-remote.remote-containers" "$windows_ext_file" 2>/dev/null; then
                            echo "installed"
                        else
                            echo "needs creds"  # Using "needs creds" status to indicate missing Dev Containers extension
                        fi
                    else
                        echo "needs creds"  # Using "needs creds" status to indicate missing WSL extension
                    fi
                else
                    echo "not installed"
                fi
            else
                # Native Linux: Check for Linux VS Code
                python3 "$SCRIPT_DIR/setup-components.py" tool-status vscode
            fi
            ;;
        warp)
            # Check for warp - on WSL, check for Windows version
            if is_wsl_windows; then
                # WSL: Check for Windows Warp
                if windows_file_exists "C:\\Program Files\\Warp\\Warp.exe" ||
                   windows_env_file_exists "LOCALAPPDATA" "Programs\\Warp\\Warp.exe"; then
                    echo "installed"
                else
                    echo "not installed"
                fi
            else
                # Native Linux: Check for Linux Warp
                python3 "$SCRIPT_DIR/setup-components.py" tool-status warp
            fi
            ;;
        wave)
            # Check for wave terminal - on WSL, check for Windows version
            if is_wsl_windows; then
                # WSL: Check for Windows Wave in common locations
                if windows_file_exists "C:\\Program Files\\Wave\\Wave.exe" ||
                   windows_env_file_exists "LOCALAPPDATA" "Programs\\waveterm\\Wave.exe" ||
                   windows_env_file_exists "LOCALAPPDATA" "Programs\\Wave\\Wave.exe"; then
                    echo "installed"
                else
                    echo "not installed"
                fi
            else
                # Native Linux: Check for Linux Wave
                python3 "$SCRIPT_DIR/setup-components.py" tool-status wave
            fi
            ;;
        opencode_desktop)
            bash "$SCRIPT_DIR/opencode-desktop/install.sh" --status || echo 'needs check'
            ;;
        amnezia_vpn)
            if [ -n "$WSL_DISTRO_NAME" ] || grep -qi microsoft /proc/version 2>/dev/null; then
                if windows_file_exists "C:\\Program Files\\AmneziaVPN\\AmneziaVPN.exe" ||
                   windows_file_exists "C:\\Program Files\\AmneziaVPN.ORG\\AmneziaVPN\\AmneziaVPN.exe"; then
                    echo "installed"
                else
                    echo "not installed"
                fi
            else
                python3 "$SCRIPT_DIR/setup-components.py" tool-status amnezia_vpn
            fi
            ;;
        0dcloud_vpn)
            if [ -n "$WSL_DISTRO_NAME" ] || grep -qi microsoft /proc/version 2>/dev/null; then
                if windows_file_exists "C:\\Program Files\\0dcloud\\0dcloud.exe"; then
                    echo "installed"
                else
                    echo "not installed"
                fi
            else
                python3 "$SCRIPT_DIR/setup-components.py" tool-status 0dcloud_vpn
            fi
            ;;
        bench_*)
            # Check if bench directory exists, has correct git remote, and is set up
            local bench_name="${component#bench_}" state detail=''
            local script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
            local config_file="$script_dir/../config/bench-config.json"

            # Get the path and URL from config
            local bench_path=$(jq -r --arg name "$bench_name" '.benches[$name].path // ""' "$config_file" 2>/dev/null)
            local bench_url=$(jq -r --arg name "$bench_name" '.benches[$name].url // ""' "$config_file" 2>/dev/null)

            if [ -z "$bench_path" ] || [ "$bench_path" = "null" ]; then
                # Fallback: check root directory
                bench_path="$bench_name"
            fi

            local full_path="$script_dir/../$bench_path"

            # Check if directory exists
            if [ -d "$full_path" ]; then
                # Check if it has a git remote
                if { [ -d "$full_path/.git" ] || [ -f "$full_path/.git" ]; } && \
                   git -C "$full_path" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                    # Verify it has the correct remote (if URL is configured)
                    if [ -n "$bench_url" ] && [ "$bench_url" != "null" ]; then
                        local current_remote=$(cd "$full_path" && git remote get-url origin 2>/dev/null)
                        if [ "$(normalize_bench_remote "$current_remote")" = "$(normalize_bench_remote "$bench_url")" ]; then
                            # Bench is installed with correct remote, check if it has infrastructure
                            if [ -d "$full_path/.devcontainer" ] || \
                               [ -d "$full_path/devcontainer.example" ] || \
                               [ -f "$full_path/Dockerfile.layer2" ] || \
                               [ -f "$full_path/setup.sh" ] || \
                               [ -f "$full_path/build-layer.sh" ] || \
                               [ -f "$full_path/scripts/build-layer.sh" ]; then
                                state="$(bench_installation_status "$bench_name")"
                            else
                                state='needs setup'
                            fi
                        else
                            state='needs check'  # Different checkout: never execute its setup script.
                            detail='Git origin does not match the expected bench repository.'
                        fi
                    else
                        # No URL configured, just check if it's a git repo
                        state="$(bench_installation_status "$bench_name")"
                    fi
                else
                    state='not installed'  # Directory exists but not a git repo
                fi
            else
                # Installed artifacts can remain after a checkout was removed.
                state="$(bench_installation_status "$bench_name")"
                [[ "$state" != 'needs setup' ]] || state='not installed'
            fi
            if [[ "${2:-}" == --detail ]]; then
                if [[ "$state" == 'needs check' && -z "$detail" ]]; then
                    if [[ -L "$full_path" || -L "${full_path%/*}" ]]; then
                        detail='Linked bench paths are not supported. Use a separate checkout.'
                    else
                        detail='Could not verify the bench checkout or Docker inventory.'
                    fi
                fi
                printf '%s\t%s\n' "$state" "$detail"
            else
                printf '%s\n' "$state"
            fi
            ;;
        *)
            echo "unknown"
            ;;
    esac
}

# A checkout is source availability; installed bench images/containers are runtime.
refresh_bench_inventory() {
    local bench state
    bench_runtime_status=()
    while IFS=$'\t' read -r bench state; do
        [[ -n "$bench" ]] && bench_runtime_status[$bench]="$state"
    done < <(python3 "$SCRIPT_DIR/setup-components.py" bench-statuses)
}

bench_installation_status() {
    local bench="$1"
    [[ -n "${bench_runtime_status[$bench]:-}" ]] || refresh_bench_inventory
    echo "${bench_runtime_status[$bench]:-needs check}"
}

refresh_component_statuses() {
    if [[ "$status_async_ui" == true ]]; then start_status_loader; return; fi
    refresh_host_tool_inventory
    local item state detail
    refresh_bench_inventory
    for item in "${!component_description[@]}"; do
        case "$item" in docker|wsl|setup_tools|workbenches_account) continue ;; esac
        if [[ "$item" == bench_* ]]; then
            IFS=$'\t' read -r state detail < <(check_component_status "$item" --detail)
            component_status[$item]=$state
            requirement_detail[$item]=$detail
        else
            component_status[$item]="$(check_component_status "$item")"
        fi
    done
    load_requirements
    host_tool_status=()
}

uninstall_component() {
    local item="$1" removal_status=0
    if is_wsl_windows && [[ "$item" =~ ^(vscode|warp|wave|amnezia_vpn|0dcloud_vpn|opencode_desktop)$ ]]; then
        local target="$item"
        [[ "$item" != amnezia_vpn ]] || target=amnezia
        [[ "$item" != 0dcloud_vpn ]] || target=0dcloud
        "$SCRIPT_DIR/setup-windows-tools.sh" --uninstall "$target" || removal_status=$?
    else
        python3 "$SCRIPT_DIR/setup-components.py" uninstall "$item" || removal_status=$?
    fi
    setup_propagate_cancel "$removal_status"
    hash -r
    if [[ "$item" == bench_* ]]; then refresh_bench_inventory; fi
    component_status[$item]="$(check_component_status "$item")"
    if [[ "$removal_status" -eq 0 && ( "${component_status[$item]}" == installed || "${component_status[$item]}" == 'needs creds' ) ]]; then
        echo "Removal needs attention: $item is still installed."
        return 1
    fi
    return "$removal_status"
}

# Load all component statuses
load_statuses() {
    refresh_host_tool_inventory
    refresh_bench_inventory
    # Load statuses for benches
    for bench in "${bench_items[@]}"; do
        local key="bench_$bench"
        local status=$(check_component_status "$key")
        component_status["$key"]="$status"

        component_checked["$key"]=false
        component_action["$key"]=""
    done

    # Load statuses for AI items
    for item in "${ai_items[@]}"; do
        if [[ "$item" == separator* ]]; then
            continue
        fi
        local status=$(check_component_status "$item")
        component_status["$item"]="$status"

        component_checked["$item"]=false
        component_action["$item"]=""
    done

    # Load statuses for tool items
    for item in "${tool_items[@]}"; do
        local status=$(check_component_status "$item")
        component_status["$item"]="$status"

        component_checked["$item"]=false
        component_action["$item"]=""
    done
    load_requirements
    host_tool_status=()
}

# Draw a single component line
draw_component() {
    local index="$1"
    local component="${component_order[$index]}"
    local is_selected=$2
    local status="${component_status[$component]}"
    local checked="${component_checked[$component]}"
    local desc="${component_description[$component]}"

    # Determine checkbox state
    local checkbox="[ ]"
    if [ "$checked" = true ]; then
        checkbox="[${GREEN}✓${NC}]"
    fi

    # Determine status color
    local status_color="$RED"
    local status_symbol="✗"
    if [[ "$status" == loading ]]; then
        status_color="$LOADING_COLOR"
        status_symbol="…"
    elif [[ "$status" == "installed" || "$status" == "configured" || "$status" == 'snapshot preserved' ]]; then
        status_color="$GREEN"
        status_symbol="✓"
    elif [[ "$status" == "needs creds" || "$status" == "needs setup" || "$status" == "needs check" || "$status" == "needs docker" || "$status" == 'image only' || "$status" == snapshot\ * ]]; then
        status_color="$YELLOW"
        status_symbol="⚠"
    fi

    # Selection highlight
    local line_prefix="  "
    local line_suffix=""
    if [ "$is_selected" = true ]; then
        line_prefix="${CYAN}▶ "
        line_suffix="${NC}"
    fi

    echo -e "${line_prefix}${checkbox} ${status_color}${status_symbol}${NC} ${desc}${line_suffix}"
}

# Draw block header
draw_block_header() {
    local block_num="$1"
    local is_current=$2
    local block_name="${block_names[$block_num]}"

    if [ "$is_current" = true ]; then
        echo -e "\n${BOLD}${YELLOW}┌─ ${block_name} ─┐${NC}"
    else
        echo -e "\n${DIM}┌─ ${block_name} ─┐${NC}"
    fi
}

# Track previous state for selective redraw
prev_selection=-1
prev_section=-1
prev_checked_state=""

# Get current checked state as string (for change detection)
get_checked_state() {
    local state=""
    for bench in "${bench_items[@]}"; do
        state+="${component_checked[bench_$bench]}:${component_action[bench_$bench]},"
    done
    for item in "${ai_items[@]}"; do
        [[ "$item" != separator* ]] && state+="${component_checked[$item]}:${component_action[$item]},"
    done
    for item in "${tool_items[@]}"; do
        state+="${component_checked[$item]}:${component_action[$item]},"
    done
    for item in vault workbenches_account ai_accounts; do
        state+="${component_checked[$item]}:${component_action[$item]},"
    done
    echo "$state"
}

# Update only the section headers line
update_section_headers() {
    # Position cursor at header line (banner=7, header box=3, nav=2 = line 13)
    tput cup 13 0
    tput el  # Clear to end of line

    local benches_active=$( [ $CURRENT_SECTION -eq 0 ] && echo "true" || echo "false" )
    local ai_active=$( [ $CURRENT_SECTION -eq 1 ] && echo "true" || echo "false" )
    local tools_active=$( [ $CURRENT_SECTION -eq 2 ] && echo "true" || echo "false" )

    local bench_header="${DIM}┌────── BENCHES ────────┐${NC}"
    local ai_header="${DIM}┌─── AI ASSISTANTS ─────┐${NC}"
    local tools_header="${DIM}┌─────── TOOLS ─────────┐${NC}"

    [ "$benches_active" = "true" ] && bench_header="${BOLD}${YELLOW}┌────── BENCHES ────────┐${NC}"
    [ "$ai_active" = "true" ] && ai_header="${BOLD}${YELLOW}┌─── AI ASSISTANTS ─────┐${NC}"
    [ "$tools_active" = "true" ] && tools_header="${BOLD}${YELLOW}┌─────── TOOLS ─────────┐${NC}"

    echo -e "${bench_header}      ${ai_header}      ${tools_header}"
}

# Redraw just the three sections content (not the whole UI)
draw_three_sections_only() {
    # Position cursor at first content line after header (line 14)
    tput cup 14 0

    draw_three_sections
}

# Update only the lines affected by cursor movement
update_selection_lines() {
    local old_sel=$1
    local old_sect=$2
    local new_sel=$3
    local new_sect=$4

    # Calculate base line offset (banner=7, header=4, nav=2 = 13 lines)
    local base_line=14

    # If section changed, just update headers and cursor lines
    if [ $old_sect -ne $new_sect ]; then
        update_section_headers
        # Need to redraw the old line in old section and new line in new section
        # For simplicity when switching sections, just do full redraw
        # Could optimize further but sections changes are less frequent
        draw_three_sections_only
        return
    fi

    # For vertical movement within same section, redraw both affected rows
    # Since we have 3 columns, we need to redraw the entire row

    # Redraw old row
    if [ $old_sel -ge 0 ]; then
        tput cup $((base_line + old_sel)) 0
        tput el  # Clear to end of line
        echo -ne "$(draw_row $old_sel)"
    fi

    # Redraw new row
    if [ $new_sel -ge 0 ]; then
        tput cup $((base_line + new_sel)) 0
        tput el  # Clear to end of line
        echo -ne "$(draw_row $new_sel)"
    fi

    # Return cursor to invisible position
    tput cup $((base_line + new_sel + 5)) 0
}

# Draw a single item line for a section
draw_item_for_section() {
    local sect=$1
    local idx=$2
    local selected=$3

    local key=""
    if [ $sect -eq 0 ]; then
        local bench="${bench_items[$idx]}"
        key="bench_$bench"
    elif [ $sect -eq 1 ]; then
        local item="${ai_items[$idx]}"
        [[ "$item" == separator* ]] && echo "" && return
        key="$item"
    else
        local item="${tool_items[$idx]}"
        key="$item"
    fi

    draw_item_compact "$key" "$selected" "true"
}

# Draw a complete row (all 3 columns) for a given index
draw_row() {
    local i=$1

    local benches_active=$( [ $CURRENT_SECTION -eq 0 ] && echo "true" || echo "false" )
    local ai_active=$( [ $CURRENT_SECTION -eq 1 ] && echo "true" || echo "false" )
    local tools_active=$( [ $CURRENT_SECTION -eq 2 ] && echo "true" || echo "false" )

    # Left column (Benches) - 24 chars wide
    local left_content="                        "
    if [ $i -lt ${#bench_items[@]} ]; then
        local bench="${bench_items[$i]}"
        local is_selected=$( [ $CURRENT_SECTION -eq 0 ] && [ $i -eq $current_selection ] && echo "true" || echo "false" )
        left_content=$(draw_item_compact "bench_$bench" "$is_selected" "$benches_active")
    fi

    # Middle column (AI) - 24 chars wide
    local middle_content="                        "
    if [ $i -lt ${#ai_items[@]} ]; then
        local item="${ai_items[$i]}"
        if [[ "$item" == separator* ]]; then
            middle_content="${DIM}────────────────────────${NC}"
        else
            local is_selected=$( [ $CURRENT_SECTION -eq 1 ] && [ $i -eq $current_selection ] && echo "true" || echo "false" )
            middle_content=$(draw_item_compact "$item" "$is_selected" "$ai_active")
        fi
    fi

    # Right column (Tools) - 24 chars wide
    local right_content="                        "
    if [ $i -lt ${#tool_items[@]} ]; then
        local item="${tool_items[$i]}"
        local is_selected=$( [ $CURRENT_SECTION -eq 2 ] && [ $i -eq $current_selection ] && echo "true" || echo "false" )
        right_content=$(draw_item_compact "$item" "$is_selected" "$tools_active")
    fi

    echo -e "${left_content}      ${middle_content}      ${right_content}"
}

# Build a complete frame off-screen; discovery never runs in the renderer.
render_setup_frame() {
    local os_label
    draw_setup_banner "$setup_ui_width"
    os_label="${setup_os_label:0:$((setup_ui_width - 20))}"
    printf '%b%s%b\n' "$SILVER" "$(setup_ui_pair "workBenches v$setup_version" "$os_label" "$setup_ui_width")" "$NC"
    printf '%b%s%b\n\n' "$SILVER_EDGE" "$(setup_ui_rule "$setup_ui_width")" "$NC"

    if [[ "$CURRENT_SECTION" == 3 ]]; then
        draw_requirements
    elif [[ "$CURRENT_SECTION" == 4 ]]; then
        draw_profiles
    else
        draw_requirements_summary
        printf '\n'
        draw_three_sections
    fi
    draw_setup_footer
}

# Commit only changed lines in one write, without blanking the screen first.
draw_ui() {
    local columns frame output='' cursor index count
    local -a lines=()
    columns="$(tput cols 2>/dev/null)"
    [[ "$columns" =~ ^[0-9]+$ ]] || columns=88
    setup_ui_width=$((columns - 1))
    (( setup_ui_width <= 87 )) || setup_ui_width=87
    (( setup_ui_width >= 36 )) || setup_ui_width=36
    frame="$(render_setup_frame)"
    mapfile -t lines <<< "$frame"

    if [[ "$setup_ui_painted" != true || "$setup_ui_frame_columns" != "$columns" ]]; then
        output=$'\033[?25l\033[0m\033[2J'
        setup_ui_previous_lines=()
    fi
    count=${#lines[@]}
    (( count >= ${#setup_ui_previous_lines[@]} )) || count=${#setup_ui_previous_lines[@]}
    for ((index=0; index<count; index++)); do
        if [[ "${lines[$index]:-}" != "${setup_ui_previous_lines[$index]:-}" ]]; then
            printf -v cursor '\033[%d;1H' "$((index + 1))"
            # Erase after writing, so shortening a row removes stale text
            # without first flashing a blank line. Removed rows are erased too.
            output+="${cursor}"$'\033[0m'"${lines[$index]:-}"$'\033[0m\033[K'
        fi
    done
    [[ -z "$output" ]] || printf '%s' "$output"
    setup_ui_previous_lines=("${lines[@]}")
    setup_ui_frame_columns=$columns
    setup_ui_painted=true
}

draw_setup_legend() {
    local row label line
    local -a entries
    local -a status=('✓ Ready' '⚠ Needs attention' '✗ Not ready' '… Checking' '· Optional')
    local -a changes=('[ ] No change' '[✓] Change selected' '[X] Remove selected' '▶ Focus')
    if [[ "$CURRENT_SECTION" == 3 ]]; then
        status=('✓ Ready' '! Needs attention' '… Checking' '› Focus')
        changes=()
    fi
    for row in Status Plan; do
        case "$row" in Status) entries=("${status[@]}") ;; Plan) entries=("${changes[@]}") ;; esac
        (( ${#entries[@]} )) || continue
        line="$row:"
        for label in "${entries[@]}"; do
            if (( ${#line} + ${#label} + 2 > setup_ui_width )); then
                printf '%b%s%b\n' "$SILVER_MUTED" "$line" "$NC"
                line='     '
            fi
            line+="  $label"
        done
        printf '%b%s%b\n' "$SILVER_MUTED" "$line" "$NC"
    done
}

# Keep action hints together and show detail only for the focused component.
draw_setup_footer() {
    if [[ "$CURRENT_SECTION" == 4 ]]; then
        printf '\n↑↓ Move  Enter/Space Open\n'
        printf '← Requirements  G Back  Q Quit\n'
        return
    fi
    local selected_item='' selected_count=0 item context action detail line space_hint='Select'
    case "$CURRENT_SECTION" in
        0) selected_item="bench_${bench_items[$current_selection]}" ;;
        1) selected_item="${ai_items[$current_selection]}" ;;
        2) selected_item="${tool_items[$current_selection]}" ;;
        3) selected_item="${requirement_items[$current_selection]}" ;;
    esac
    for item in "${!component_checked[@]}"; do
        [[ "${component_checked[$item]}" != true ]] || selected_count=$((selected_count + 1))
    done
    context="${component_description[$selected_item]} · $(setup_status_label "${component_status[$selected_item]}")"
    action="${component_action[$selected_item]}"
    if [[ -n "$action" ]]; then
        case "$action" in
            uninstall) context="${component_description[$selected_item]} · Remove; projects and credentials kept" ;;
            *) context+=" → $action" ;;
        esac
    fi
    case "$selected_item" in
        host_shell) context='Shell setup · Replaces shell settings' ;;
        workspace_repo) context='Org workspace · May create a GitHub repository' ;;
    esac
    printf '\n%b%s%b\n' "$SILVER_EDGE" "$(setup_ui_rule "$setup_ui_width")" "$NC"
    printf '%b%s%b\n' "$SILVER" "$(setup_ui_pair "$context" "Changes selected: $selected_count" "$setup_ui_width")" "$NC"
    if [[ "$CURRENT_SECTION" != 3 && "${component_status[$selected_item]}" == 'needs check' ]]; then
        printf '%bSelection blocked. R refreshes.%b\n' "$YELLOW" "$NC"
        detail="${requirement_detail[$selected_item]:-Check the setup log for the failed status check.}"
        while [[ -n "$detail" ]]; do
            line="${detail:0:$setup_ui_width}"
            if (( ${#detail} > setup_ui_width )) && [[ "$line" == *' '* ]]; then line="${line% *}"; fi
            printf '%b%s%b\n' "$SILVER_MUTED" "$line" "$NC"
            detail="${detail:${#line}}"
            detail="${detail# }"
        done
        space_hint='Blocked'
    fi
    draw_setup_legend
    if [[ "$CURRENT_SECTION" == 3 ]]; then
        case "$selected_item" in
            docker|wsl|setup_tools|vault)
                space_hint="$(workbenches_requirement_action "$selected_item" "${component_status[$selected_item]}" "${component_status[workbenches_account]}")" ;;
            *) [[ "${component_checked[$selected_item]}" != true ]] || space_hint='Undo' ;;
        esac
        printf '%bNavigation:%b ↑↓ Move  Space %s  ← Tools  G Profiles  P Back\n' "$SILVER_MUTED" "$NC" "$space_hint"
    elif [[ "${component_status[$selected_item]}" == snapshot\ * ]]; then
        draw_snapshot_hint "${component_status[$selected_item]}"
        printf '%bNavigation:%b ↑↓ Move  ←→ Section\n' "$SILVER_MUTED" "$NC"
    else
        printf '%bNavigation:%b ↑↓ Move  ←→ Section  Space %s  D Remove\n' "$SILVER_MUTED" "$NC" "$space_hint"
        printf '%b            P Requirements  G Profiles%b\n' "$SILVER_MUTED" "$NC"
    fi
    if [[ "$CURRENT_SECTION" == 3 && "$selected_item" =~ ^(docker|wsl|setup_tools|vault)$ ]]; then
        printf '%b            Enter %s  R Refresh  Q Quit%b\n' "$SILVER_MUTED" "$space_hint" "$NC"
    else
        printf '%b            R Refresh  Enter Apply  Q Quit%b\n' "$SILVER_MUTED" "$NC"
    fi
}

draw_snapshot_hint() {
    case "$1" in
        'snapshot recoverable')
            printf '%s\n' 'Space: Recover existing bench' 'Keeps the stopped bench and its rollback.'
            ;;
        'snapshot preserved')
            printf '%s\n' 'Existing bench and rollback preserved.' 'Update and removal are unavailable here.'
            ;;
        'snapshot protected')
            printf '%s\n' 'Space: Repair (save verification only)' 'No stop, update or removal.'
            ;;
        'snapshot missing')
            printf '%s\n' 'Space: Repair from backup (.yml + .json)' '~/.local/state/openbenches/snapshot-import/'
            ;;
        'snapshot verified')
            printf '%s\n' 'Snapshot records verified. No Docker changes.' 'Update and removal remain blocked.'
            ;;
        'snapshot unverified')
            printf '%s\n' 'Saved snapshot evidence did not match.' 'The existing container was left alone.'
            ;;
    esac
}


# Draw three sections side by side
draw_three_sections() {
    local benches_active=$( [ $CURRENT_SECTION -eq 0 ] && echo "true" || echo "false" )
    local ai_active=$( [ $CURRENT_SECTION -eq 1 ] && echo "true" || echo "false" )
    local tools_active=$( [ $CURRENT_SECTION -eq 2 ] && echo "true" || echo "false" )

    # Section headers (borders adjusted to match content)
    local bench_header="${DIM}┌────── BENCHES ────────┐${NC}"
    local ai_header="${DIM}┌─── AI ASSISTANTS ─────┐${NC}"
    local tools_header="${DIM}┌─────── TOOLS ─────────┐${NC}"

    [ "$benches_active" = "true" ] && bench_header="${BOLD}${YELLOW}┌────── BENCHES ────────┐${NC}"
    [ "$ai_active" = "true" ] && ai_header="${BOLD}${YELLOW}┌─── AI ASSISTANTS ─────┐${NC}"
    [ "$tools_active" = "true" ] && tools_header="${BOLD}${YELLOW}┌─────── TOOLS ─────────┐${NC}"

    echo -e "${bench_header}      ${ai_header}      ${tools_header}"

    # Draw items in all three columns
    local max_items=${#bench_items[@]}
    [ ${#ai_items[@]} -gt $max_items ] && max_items=${#ai_items[@]}
    [ ${#tool_items[@]} -gt $max_items ] && max_items=${#tool_items[@]}

    for ((i=0; i<$max_items; i++)); do
        # Left column (Benches) - 24 chars wide
        local left_content="                        "
        if [ $i -lt ${#bench_items[@]} ]; then
            local bench="${bench_items[$i]}"
            local is_selected=$( [ $CURRENT_SECTION -eq 0 ] && [ $i -eq $current_selection ] && echo "true" || echo "false" )
            left_content=$(draw_item_compact "bench_$bench" "$is_selected" "$benches_active")
        fi

        # Middle column (AI) - 24 chars wide
        local middle_content="                        "
        if [ $i -lt ${#ai_items[@]} ]; then
            local item="${ai_items[$i]}"
            if [[ "$item" == separator* ]]; then
                middle_content="${DIM}────────────────────────${NC}"
            else
                local is_selected=$( [ $CURRENT_SECTION -eq 1 ] && [ $i -eq $current_selection ] && echo "true" || echo "false" )
                middle_content=$(draw_item_compact "$item" "$is_selected" "$ai_active")
            fi
        fi

        # Right column (Tools) - 24 chars wide
        local right_content="                        "
        if [ $i -lt ${#tool_items[@]} ]; then
            local item="${tool_items[$i]}"
            local is_selected=$( [ $CURRENT_SECTION -eq 2 ] && [ $i -eq $current_selection ] && echo "true" || echo "false" )
            right_content=$(draw_item_compact "$item" "$is_selected" "$tools_active")
        fi

        echo -e "${left_content}      ${middle_content}      ${right_content}"
    done

    # Section footers (borders adjusted to match content)
    local bench_footer="${DIM}└───────────────────────┘${NC}"
    local ai_footer="${DIM}└───────────────────────┘${NC}"
    local tools_footer="${DIM}└───────────────────────┘${NC}"

    [ "$benches_active" = "true" ] && bench_footer="${BOLD}${YELLOW}└───────────────────────┘${NC}"
    [ "$ai_active" = "true" ] && ai_footer="${BOLD}${YELLOW}└───────────────────────┘${NC}"
    [ "$tools_active" = "true" ] && tools_footer="${BOLD}${YELLOW}└───────────────────────┘${NC}"

    echo -e "${bench_footer}      ${ai_footer}      ${tools_footer}"
}

# Draw a single item (compact version for 3-column layout)
draw_item_compact() {
    local key="$1"
    local is_selected="$2"
    local section_active="$3"

    local checked="${component_checked[$key]}"
    local desc="${component_description[$key]}"
    local status="${component_status[$key]}"
    [[ -n "$status" ]] || status=loading

    # Checkbox with action indicator
    local checkbox="[ ]"
    local action="${component_action[$key]}"

    if [ "$checked" = true ]; then
        if [[ "$action" == "uninstall" ]]; then
            checkbox="[${RED}X${NC}]"
        else
            checkbox="[${GREEN}✓${NC}]"
        fi
    fi

    # Status indicator
    local status_color="$RED"
    local status_symbol="✗"

    if [[ "$status" == loading ]]; then
        status_color="$LOADING_COLOR"
        status_symbol="…"
    elif [[ "$status" == "installed" || "$status" == "configured" || "$status" == 'snapshot preserved' ]]; then
        status_color="$GREEN"
        status_symbol="✓"
    elif [[ "$status" == "needs creds" || "$status" == "needs setup" || "$status" == "needs check" || "$status" == "needs docker" || "$status" == 'image only' || "$status" == snapshot\ * ]]; then
        status_color="$YELLOW"
        status_symbol="⚠"
    elif [[ "$status" == optional ]]; then
        status_color="$DIM"
        status_symbol="·"
    fi

    # Selection highlight
    local prefix="  "
    if [ "$is_selected" = "true" ] && [ "$section_active" = "true" ]; then
        prefix="${CYAN}▶ "
    fi

    # Format with proper width (24 chars total for each column)
    # Using 16 chars for description to reach total of 24 visible chars
    # Breakdown: prefix(2) + checkbox(3) + space(1) + status(1) + space(1) + desc(16) = 24
    printf "%b%s %b%s%b %-16s" "$prefix" "$checkbox" "$status_color" "$status_symbol" "$NC" "${desc:0:16}"
}

# Handle keyboard input
handle_input() {
    local key

    # Read single character
    local read_status
    local -a read_options=(-rsn1)
    [[ "$status_checks_running" != true ]] || read_options+=(-t 0.15)
    if IFS= read "${read_options[@]}" key; then :; else
        read_status=$?
        if [[ "$status_checks_running" == true && "$read_status" -gt 128 ]]; then return 3; fi
        return 2
    fi

    # Handle escape sequences (arrow keys, etc.)
    if [[ $key == $'\x1b' ]]; then
        read -rsn2 -t 0.1 key
        case "$key" in
            '[A') # Up arrow - move up in current section
                if [ $current_selection -gt 0 ]; then
                    ((current_selection--))
                    # Skip separators in AI section
                    if [ $CURRENT_SECTION -eq 1 ]; then
                        local item="${ai_items[$current_selection]}"
                        while [[ "$item" == separator* ]] && [ $current_selection -gt 0 ]; do
                            ((current_selection--))
                            item="${ai_items[$current_selection]}"
                        done
                    fi
                fi
                ;;
            '[B') # Down arrow - move down in current section
                local max_idx
                if [ $CURRENT_SECTION -eq 0 ]; then
                    max_idx=$((${#bench_items[@]} - 1))
                elif [ $CURRENT_SECTION -eq 1 ]; then
                    max_idx=$((${#ai_items[@]} - 1))
                elif [ $CURRENT_SECTION -eq 2 ]; then
                    max_idx=$((${#tool_items[@]} - 1))
                elif [ $CURRENT_SECTION -eq 4 ]; then
                    max_idx=$((${#profile_items[@]} - 1))
                else
                    max_idx=$((${#requirement_items[@]} - 1))
                fi

                if [ $current_selection -lt $max_idx ]; then
                    ((current_selection++))
                    # Skip separators in AI section
                    if [ $CURRENT_SECTION -eq 1 ]; then
                        local item="${ai_items[$current_selection]}"
                        while [[ "$item" == separator* ]] && [ $current_selection -lt $max_idx ]; do
                            ((current_selection++))
                            item="${ai_items[$current_selection]}"
                        done
                    fi
                fi
                ;;
            '[C') # Right arrow - switch section right
                if [ $CURRENT_SECTION -lt 4 ]; then
                    if [[ "$CURRENT_SECTION" == 2 ]]; then
                        requirements_return_section=$CURRENT_SECTION
                        requirements_return_selection=$current_selection
                    elif [[ "$CURRENT_SECTION" == 3 ]]; then
                        profiles_return_section=$CURRENT_SECTION
                        profiles_return_selection=$current_selection
                    fi
                    ((CURRENT_SECTION++))
                    current_selection=0
                fi
                ;;
            '[D') # Left arrow - switch section left
                if [ $CURRENT_SECTION -gt 0 ]; then
                    ((CURRENT_SECTION--))
                    current_selection=0
                fi
                ;;
        esac
    else
        case "$key" in
            s|S)
                if [[ "$CURRENT_SECTION" == 3 && -n "${WSL_DISTRO_NAME:-}" ]]; then
                    if ! setup_required_ready; then
                        requirements_notice='Get native Docker and Tools ready before configuring Docker SSH.'
                    else
                        stop_status_loader
                        printf '%b\033[%d;1H' "$SHOW_CURSOR" "$(( ${#setup_ui_previous_lines[@]} + 1 ))"
                        setup_ui_painted=false
                        if bash "$SCRIPT_DIR/setup-wsl-docker-ssh.sh"; then
                            requirements_notice='Windows Docker SSH is ready.'
                        else
                            requirements_notice='Windows Docker SSH was not enabled. See the output above.'
                        fi
                        read -r -p 'Press Enter to return to setup: ' _ || :
                    fi
                    draw_ui
                fi
                ;;
            ' '|d|D) # Space toggles install/update; D toggles explicit removal.
                if [[ "$CURRENT_SECTION" == 4 ]]; then
                    [[ "$key" != ' ' ]] || activate_profile || return "$?"
                    return 0
                fi
                local input_key="$key"
                local key=""
                if [ $CURRENT_SECTION -eq 0 ]; then
                    local bench="${bench_items[$current_selection]}"
                    key="bench_$bench"
                elif [ $CURRENT_SECTION -eq 1 ]; then
                    local item="${ai_items[$current_selection]}"
                    if [[ "$item" == separator* ]]; then
                        return 0  # Skip separators
                    fi
                    key="$item"
                elif [ $CURRENT_SECTION -eq 2 ]; then
                    local item="${tool_items[$current_selection]}"
                    key="$item"
                else
                    key="${requirement_items[$current_selection]}"
                    case "$key" in
                        docker|wsl|setup_tools|vault)
                            [[ "$input_key" != d && "$input_key" != D ]] || return 0
                            activate_requirement "$key" || return "$?"
                            return 0 ;;
                    esac
                fi

                # Determine action based on current status
                [[ -n "$key" ]] || return 0
                local status="${component_status[$key]}"
                local is_installed=false
                case "$status" in
                    'snapshot recoverable'|'snapshot protected'|'snapshot missing')
                        [[ "$key" == bench_* && "$input_key" == ' ' ]] || return 0
                        local operation=repair-bench
                        [[ "$status" != 'snapshot recoverable' ]] || operation=recover-bench
                        if [[ "$status_checks_running" == true ]] || ! setup_required_ready; then
                            requirements_notice='Wait for workstation checks before recovery.'
                        elif requirements_notice="$(python3 "$SCRIPT_DIR/setup-components.py" "$operation" "${key#bench_}")"; then
                            component_checked[$key]=false
                            component_action[$key]=''
                            if [[ "$operation" == repair-bench ]]; then
                                component_status[$key]='snapshot verified'
                            else
                                refresh_component_statuses
                            fi
                        elif [[ "$operation" == repair-bench ]]; then
                            requirements_notice='Repair failed. Check the private backup pair and container identity.'
                        else
                            requirements_notice='Recovery could not verify or save the snapshot. No container was changed.'
                        fi
                        draw_ui
                        return 0
                        ;;
                    snapshot\ *) return 0 ;;
                esac
                [[ "$status" != 'needs check' && "$status" != loading ]] || return 0
                [[ "$status" == "installed" || "$status" == "needs creds" || "$status" == 'image only' ]] && is_installed=true

                local requested="install"
                [[ "$is_installed" == true ]] && requested="update"
                if [[ "$key" == host_shell || "$key" == workspace_repo || "$key" == ai_accounts || "$key" == workbenches_account ]]; then
                    [[ "$input_key" != d && "$input_key" != D ]] || return 0
                    requested=install
                fi
                if [[ "$input_key" == d || "$input_key" == D ]]; then
                    [[ "$is_installed" == true || ( "$key" == bench_* && "$status" == 'needs docker' ) ]] || return 0
                    requested="uninstall"
                fi
                if [[ "${component_action[$key]}" == "$requested" ]]; then
                    component_checked["$key"]=false
                    component_action["$key"]=""
                else
                    component_checked["$key"]=true
                    component_action["$key"]="$requested"
                fi
                ;;
            ''|$'\r'|$'\n') # Enter activates a focused service button.
                if [[ "$CURRENT_SECTION" == 4 ]]; then activate_profile; return "$?"; fi
                if [[ "$CURRENT_SECTION" == 3 ]]; then
                    local requirement="${requirement_items[$current_selection]}"
                    case "$requirement" in
                        docker|wsl|setup_tools|vault) activate_requirement "$requirement"; return "$?" ;;
                    esac
                fi
                if [[ "$status_async_ui" == true ]] && { [[ "$status_checks_running" == true ]] || ! setup_required_ready; }; then
                    requirements_notice='Wait for checks and resolve workstation requirements before Apply.'
                    draw_ui
                    return 0
                fi
                return 1
                ;;
            'r'|'R') requirements_notice=''; refresh_component_statuses; draw_ui ;;
            'p'|'P')
                if [[ "$CURRENT_SECTION" == 3 ]]; then
                    CURRENT_SECTION=$requirements_return_section
                    current_selection=$requirements_return_selection
                else
                    requirements_return_section=$CURRENT_SECTION
                    requirements_return_selection=$current_selection
                    CURRENT_SECTION=3
                    current_selection=0
                fi ;;
            'g'|'G')
                if [[ "$CURRENT_SECTION" == 4 ]]; then
                    CURRENT_SECTION=$profiles_return_section
                    current_selection=$profiles_return_selection
                else
                    profiles_return_section=$CURRENT_SECTION
                    profiles_return_selection=$current_selection
                    CURRENT_SECTION=4
                    current_selection=0
                fi ;;
            'v'|'V') # Vault action is available beside its main-screen status.
                activate_requirement vault || return "$?" ;;
            'q'|'Q') # Quit
                return 2
                ;;
        esac
    fi

    return 0
}

# Setup OpenAI API Key
setup_openai_key_interactive() {
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${BLUE}  OpenAI API Key Setup (for GPT-4 and GPT-5)${NC}"
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo -e "${YELLOW}① Login to OpenAI and get your API key:${NC}"
    echo ""
    echo -e "   ${GREEN}➤ Click here or copy URL:${NC}"
    echo -e "   ${CYAN}${BOLD}https://platform.openai.com/api-keys${NC}"
    echo ""
    echo -e "${YELLOW}② Steps to get your API key:${NC}"
    echo -e "   ${DIM}1. Log in to your OpenAI account${NC}"
    echo -e "   ${DIM}2. Click '+ Create new secret key'${NC}"
    echo -e "   ${DIM}3. Copy the key (it starts with 'sk-')${NC}"
    echo ""
    echo -e "${YELLOW}③ Paste your API key below:${NC}"
    echo ""

    while true; do
        echo -e "${CYAN}┌────────────────────────────────────────────────────────────┐${NC}"
        echo -e "${CYAN}│ ${BOLD}OpenAI API Key:${NC}${CYAN}                                             │${NC}"
        echo -e "${CYAN}└────────────────────────────────────────────────────────────┘${NC}"
        setup_read "  sk-" openai_key
        openai_key="sk-$openai_key"

        if [ -z "$openai_key" ]; then
            echo -e "${RED}✗ API key cannot be empty.${NC}"
            setup_read "Try again? [Y/n]: " retry
            [[ "$retry" =~ ^[Nn] ]] && return 1
        elif [[ ! "$openai_key" =~ ^sk- ]]; then
            echo -e "${RED}✗ Invalid OpenAI API key format. Keys should start with 'sk-'${NC}"
            setup_read "Try again? [Y/n]: " retry
            [[ "$retry" =~ ^[Nn] ]] && return 1
        else
            echo -e "${YELLOW}Testing API key...${NC}"
            local test_response
            test_response=$(curl -s -X POST "https://api.openai.com/v1/chat/completions" \
                -H "Authorization: Bearer $openai_key" \
                -H "Content-Type: application/json" \
                -d '{
                    "model": "gpt-4o-mini",
                    "messages": [{"role": "user", "content": "Hi"}],
                    "max_tokens": 5
                }' 2>/dev/null)

            if echo "$test_response" | grep -q '"choices"'; then
                echo -e "${GREEN}✓ OpenAI API key validated successfully!${NC}"
                export OPENAI_API_KEY="$openai_key"
                # Save to shell profile
                save_to_profile "OPENAI_API_KEY" "$openai_key"
                return 0
            else
                echo -e "${RED}✗ API key validation failed.${NC}"
                local error_msg=$(echo "$test_response" | grep -o '"message":"[^"]*"' | head -1)
                [ -n "$error_msg" ] && echo "  Error: $error_msg"
                setup_read "Try again? [Y/n]: " retry
                [[ "$retry" =~ ^[Nn] ]] && return 1
            fi
        fi
    done
}

# Setup Anthropic API Key
setup_anthropic_key_interactive() {
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${BLUE}  Anthropic (Claude) API Key Setup${NC}"
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo -e "${YELLOW}① Login to Anthropic Console and get your API key:${NC}"
    echo ""
    echo -e "   ${GREEN}➤ Click here or copy URL:${NC}"
    echo -e "   ${CYAN}${BOLD}https://console.anthropic.com/account/keys${NC}"
    echo ""
    echo -e "${YELLOW}② Steps to get your API key:${NC}"
    echo -e "   ${DIM}1. Log in to your Anthropic account${NC}"
    echo -e "   ${DIM}2. Click '+ Create Key' or copy existing key${NC}"
    echo -e "   ${DIM}3. Copy the key (it starts with 'sk-')${NC}"
    echo ""
    echo -e "${YELLOW}③ Paste your API key below:${NC}"
    echo ""

    while true; do
        echo -e "${CYAN}┌────────────────────────────────────────────────────────────┐${NC}"
        echo -e "${CYAN}│ ${BOLD}Anthropic API Key:${NC}${CYAN}                                          │${NC}"
        echo -e "${CYAN}└────────────────────────────────────────────────────────────┘${NC}"
        setup_read "  sk-" anthropic_key
        anthropic_key="sk-$anthropic_key"

        if [ -z "$anthropic_key" ]; then
            echo -e "${RED}✗ API key cannot be empty.${NC}"
            setup_read "Try again? [Y/n]: " retry
            [[ "$retry" =~ ^[Nn] ]] && return 1
        elif [[ ! "$anthropic_key" =~ ^sk- ]]; then
            echo -e "${RED}✗ Invalid Anthropic API key format. Keys should start with 'sk-'${NC}"
            setup_read "Try again? [Y/n]: " retry
            [[ "$retry" =~ ^[Nn] ]] && return 1
        else
            echo -e "${YELLOW}Testing API key...${NC}"
            local test_response
            test_response=$(curl -s -X POST "https://api.anthropic.com/v1/messages" \
                -H "x-api-key: $anthropic_key" \
                -H "Content-Type: application/json" \
                -H "anthropic-version: 2023-06-01" \
                -d '{
                    "model": "claude-3-haiku-20240307",
                    "max_tokens": 5,
                    "messages": [{"role": "user", "content": "Hi"}]
                }' 2>/dev/null)

            if echo "$test_response" | grep -q '"content"'; then
                echo -e "${GREEN}✓ Anthropic API key validated successfully!${NC}"
                export ANTHROPIC_API_KEY="$anthropic_key"
                save_to_profile "ANTHROPIC_API_KEY" "$anthropic_key"
                return 0
            else
                echo -e "${RED}✗ API key validation failed.${NC}"
                local error_msg=$(echo "$test_response" | grep -o '"message":"[^"]*"' | head -1)
                [ -n "$error_msg" ] && echo "  Error: $error_msg"
                setup_read "Try again? [Y/n]: " retry
                [[ "$retry" =~ ^[Nn] ]] && return 1
            fi
        fi
    done
}

# Setup Claude Session Token
setup_claude_session_interactive() {
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${BLUE}  Claude Session Token Setup (Browser-Based Auth)${NC}"
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo -e "${YELLOW}① Login to Claude and open DevTools:${NC}"
    echo ""
    echo -e "   ${GREEN}➤ Click here or copy URL:${NC}"
    echo -e "   ${CYAN}${BOLD}https://claude.ai/${NC}"
    echo ""
    echo -e "${YELLOW}② Get your session key from browser cookies:${NC}"
    echo -e "   ${DIM}1. Press F12 to open DevTools${NC}"
    echo -e "   ${DIM}2. Go to: Application → Cookies → https://claude.ai${NC}"
    echo -e "   ${DIM}3. Find 'sessionKey' and copy its value${NC}"
    echo -e "   ${DIM}4. It starts with 'sk-ant-sid'${NC}"
    echo ""
    echo -e "${YELLOW}③ Paste your session key below:${NC}"
    echo ""

    while true; do
        echo -e "${CYAN}┌────────────────────────────────────────────────────────────┐${NC}"
        echo -e "${CYAN}│ ${BOLD}Claude Session Key:${NC}${CYAN}                                         │${NC}"
        echo -e "${CYAN}└────────────────────────────────────────────────────────────┘${NC}"
        setup_read "  " session_key

        if [ -z "$session_key" ]; then
            echo -e "${RED}✗ Session key cannot be empty.${NC}"
            setup_read "Try again? [Y/n]: " retry
            [[ "$retry" =~ ^[Nn] ]] && return 1
        elif [[ ! "$session_key" =~ ^sk-ant-sid ]]; then
            echo -e "${YELLOW}⚠️  Warning: Session key format doesn't match expected pattern.${NC}"
            setup_read "Continue anyway? [y/N]: " continue_anyway
            [[ ! "$continue_anyway" =~ ^[Yy] ]] && continue
        fi

        mkdir -p "$HOME/.claude"
        cat > "$HOME/.claude/config.json" << EOF
{
  "sessionKey": "$session_key",
  "createdAt": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
  "createdBy": "workBenches interactive setup"
}
EOF
        chmod 600 "$HOME/.claude/config.json"
        echo -e "${GREEN}✓ Claude session key saved to ~/.claude/config.json${NC}"
        return 0
    done
}

# Save API key to shell profile
save_to_profile() {
    local key_name="$1"
    local key_value="$2"
    local shell_profile

    if [ -n "$ZSH_VERSION" ]; then
        shell_profile="$HOME/.zshrc"
    elif [ -n "$BASH_VERSION" ]; then
        shell_profile="$HOME/.bashrc"
    else
        shell_profile="$HOME/.profile"
    fi

    if grep -q "^export $key_name=" "$shell_profile" 2>/dev/null; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            sed -i "" "s/^export $key_name=.*/export $key_name='$key_value'/" "$shell_profile"
        else
            sed -i "s/^export $key_name=.*/export $key_name='$key_value'/" "$shell_profile"
        fi
    else
        echo "" >> "$shell_profile"
        echo "# workBenches AI API Key" >> "$shell_profile"
        echo "export $key_name='$key_value'" >> "$shell_profile"
    fi

    echo -e "${BLUE}  Saved to $shell_profile${NC}"
}

# Check if a directory is safe for cloning a repo into
# Returns:
#   0 = Safe to remove and clone (empty or only temp files)
#   10 = Safe to clone alongside (no conflicts with existing files)
#   1 = NOT safe (has conflicts or important files)
check_dir_safe_to_replace() {
    local dir="$1"
    local repo_url="$2"  # Optional: URL of repo being cloned

    if [ ! -d "$dir" ]; then
        # Directory doesn't exist, safe to clone
        return 0
    fi

    # Get list of files (excluding . and ..)
    local files
    files=$(ls -A "$dir" 2>/dev/null)

    if [ -z "$files" ]; then
        # Directory is empty, safe to remove and replace
        return 0
    fi

    # Check if only safe-to-remove files exist
    # Safe files: .DS_Store, Zone.Identifier files, desktop.ini, Thumbs.db
    local safe_patterns=(".DS_Store" "*:Zone.Identifier" "desktop.ini" "Thumbs.db")
    local has_unsafe=false

    for file in $files; do
        local is_safe=false
        for pattern in "${safe_patterns[@]}"; do
            if [[ "$file" == $pattern ]]; then
                is_safe=true
                break
            fi
        done
        if [ "$is_safe" = false ]; then
            has_unsafe=true
            break
        fi
    done

    if [ "$has_unsafe" = false ]; then
        # Only safe temp files, OK to remove and replace
        return 0
    fi

    # Has real files - if repo URL provided, check for conflicts
    if [ -n "$repo_url" ] && [ "$repo_url" != "null" ]; then
        log "Checking for file conflicts between existing directory and repo"

        # Clone to temp location to see what files would be created
        local temp_dir=$(mktemp -d)
        if workbenches_clone "$repo_url" "$temp_dir" --depth=1 --quiet 2>/dev/null; then
            # Get list of files/folders that would be created (top-level only)
            local repo_items
            repo_items=$(cd "$temp_dir" && ls -A | grep -v "^\.git$")

            # Check if any existing files/folders would conflict
            local has_conflict=false
            for item in $repo_items; do
                if [ -e "$dir/$item" ]; then
                    log "Conflict found: $item exists in both locations"
                    has_conflict=true
                    break
                fi
            done

            # Cleanup temp directory
            rm -rf "$temp_dir"

            if [ "$has_conflict" = false ]; then
                # No conflicts - safe to clone alongside existing files
                log "No file conflicts detected, can clone alongside"
                return 10  # Special code: clone alongside
            fi
        else
            # Failed to clone to temp - fall back to blocking
            rm -rf "$temp_dir" 2>/dev/null
        fi
    fi

    # Has unsafe files or conflicts - not safe
    return 1
}

# Process selected items
process_selections() {
    log "Processing selections - applying configuration changes"
    echo -e "${SHOW_CURSOR}"
    if [[ "${WORKBENCHES_INSTALL_SCREEN:-}" != 1 ]]; then
        clear

        echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${BLUE}  Applying Configuration Changes${NC}"
        echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════════════════${NC}"
        echo ""
    else
        printf '\nApplying selected components…\n'
    fi

    local any_selected=false
    local success_count=0
    local fail_count=0 active_component=""
    local -A failed_components=()
    local script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local config_file="$script_dir/../config/bench-config.json"

    # Process benches
    for bench in "${bench_items[@]}"; do
        local key="bench_$bench"
        if [[ "${component_checked[$key]}" == true && -n "${component_action[$key]}" ]]; then
            active_component="$key"
            local action="${component_action[$key]}"
            local status="${component_status[$key]}"
            if [[ "$status" == 'needs check' || "$status" == 'needs docker' || "$status" == snapshot\ * ]]; then
                any_selected=true
                echo "Needs attention: cannot verify $bench runtime/checkout; refresh after restoring Docker or the expected checkout."
                failed_components[$active_component]=true; ((fail_count++))
                continue
            fi

            # Installed benches with no pending action: check Layer 2/3 images, skip if current
            if [[ "$status" == "installed" && -z "$action" ]]; then
                local bench_path=$(jq -r --arg name "$bench" '.benches[$name].path // $name' "$config_file" 2>/dev/null)
                local full_bench_path="$script_dir/../$bench_path"
                local image_repo
                image_repo=$(bench_dir_to_image_repo "$bench")
                local l2_image="${image_repo}:latest"
                local l3_image="${image_repo}:$(whoami)"

                local l2_exists=false
                local l3_exists=false
                docker image inspect "$l2_image" >/dev/null 2>&1 && l2_exists=true
                docker image inspect "$l3_image" >/dev/null 2>&1 && l3_exists=true

                # Also check docker-compose-style names (e.g. sim-bench-gene_bench:latest)
                # These are complete images — no separate Layer 3 needed
                if [ "$l2_exists" = false ] && [ "$l3_exists" = false ]; then
                    local compose_match=$(docker images --format '{{.Repository}}:{{.Tag}}' | grep -i "^${image_repo}" | head -1)
                    if [ -n "$compose_match" ]; then
                        l3_image="$compose_match"
                        l3_exists=true
                    fi
                fi

                if [ "$l2_exists" = true ] && [ "$l3_exists" = true ]; then
                    echo -e "${BOLD}${CYAN}▶ $bench${NC} ${GREEN}✓ up to date${NC} ${DIM}($l2_image + $l3_image)${NC}"
                    log "$bench: Layer 2 and Layer 3 images present, skipping"
                    ((success_count++))
                    continue
                elif [ "$l2_exists" = true ] && [ "$l3_exists" = false ]; then
                    echo -e "${BOLD}${CYAN}▶ $bench${NC} ${YELLOW}⚠ Layer 3 image missing${NC} ${DIM}(run: ensure-layer3.sh --base $l2_image)${NC}"
                    log "$bench: Layer 2 exists but Layer 3 ($l3_image) missing"
                    ((success_count++))
                    continue
                elif [ "$l2_exists" = false ] && [ "$l3_exists" = true ]; then
                    # Old-style :$USER image exists but no :latest — still functional
                    echo -e "${BOLD}${CYAN}▶ $bench${NC} ${GREEN}✓ up to date${NC} ${DIM}($l3_image)${NC}"
                    log "$bench: Layer 3 image present (legacy naming), skipping"
                    ((success_count++))
                    continue
                else
                    # No images at all — needs build, fall through to install path
                    echo -e "${BOLD}${CYAN}▶ $bench${NC} ${YELLOW}⚠ no Docker image found, will build${NC}"
                    log "$bench: no images found, falling through to install"
                fi
            fi

            any_selected=true

            if [[ "$action" == "uninstall" ]]; then
                log "Uninstalling bench: $bench"
                echo -e "${BOLD}${CYAN}▶ Uninstalling: $bench${NC}"
                local bench_path=$(jq -r --arg name "$bench" '.benches[$name].path // $name' "$config_file" 2>/dev/null)
                if uninstall_component "$key"; then
                    ((success_count++))
                else
                    local removal_status=$?
                    setup_propagate_cancel "$removal_status"
                    failed_components[$active_component]=true; ((fail_count++))
                fi
                echo ""
            else
                # Check if needs setup vs install
                if [[ "$status" == "needs creds" || "$status" == "needs setup" || "$status" == "needs check" || "$status" == 'image only' ]]; then
                    # Bench is installed but not set up
                    log "Setting up bench: $bench"
                    echo -e "${BOLD}${CYAN}▶ Setting up: $bench${NC}"
                    local bench_path=$(jq -r --arg name "$bench" '.benches[$name].path // $name' "$config_file" 2>/dev/null)
                    local full_bench_path="$script_dir/../$bench_path"
                    local setup_script="$full_bench_path/setup.sh"

                    # If it's a git repo, fetch latest updates first
                    if [[ "${WORKBENCHES_FROZEN:-}" != 1 ]] && { [ -d "$full_bench_path/.git" ] || [ -f "$full_bench_path/.git" ]; }; then
                        local bench_url=$(jq -r --arg name "$bench" '.benches[$name].url // ""' "$config_file" 2>/dev/null)
                        if [ -n "$bench_url" ] && [ "$bench_url" != "null" ]; then
                            echo -e "  ${YELLOW}Fetching latest updates from: $bench_url${NC}"
                            log "Fetching updates for $bench before setup"

                            # Fetch in background with spinner
                            (
                                cd "$full_bench_path" && git fetch --all >> "$LOG_FILE" 2>&1 && git pull >> "$LOG_FILE" 2>&1
                                echo $? > /tmp/fetch_status_$$
                            ) &
                            local fetch_pid=$!
                            show_spinner $fetch_pid "Fetching updates for $bench"

                            local fetch_status=$(cat /tmp/fetch_status_$$ 2>/dev/null || echo "1")
                            rm -f /tmp/fetch_status_$$

                            if [ "$fetch_status" -eq 0 ]; then
                                log "Successfully fetched and pulled updates for $bench"
                                echo -e "  ${GREEN}✓ Updated to latest version${NC}"
                            else
                                log "WARNING: Failed to fetch updates for $bench"
                                echo -e "  ${YELLOW}⚠ Failed to fetch updates, continuing with current version${NC}"
                            fi
                        fi
                    fi

                    if [ -f "$setup_script" ]; then
                        log "Running setup script: $setup_script"
                        echo -e "  ${YELLOW}Running setup script...${NC}"
                        echo -e "  ${DIM}This may take several minutes...${NC}"

                        # Run setup in background with spinner (cd to bench dir first)
                        (
                            python3 "$script_dir/setup-bench-runtime.py" --bench "$bench" --setup "$setup_script" >> "$LOG_FILE" 2>&1
                            echo $? > /tmp/setup_status_$$
                        ) &
                        local setup_pid=$!
                        show_spinner $setup_pid "Setting up $bench" "$BENCH_BUILD_TIMEOUT_SECONDS" build

                        local setup_status=$(cat /tmp/setup_status_$$ 2>/dev/null || echo "1")
                        rm -f /tmp/setup_status_$$

                        if [ "$setup_status" -eq 0 ]; then
                            log "Successfully set up $bench"
                            echo -e "  ${GREEN}✓ $bench is ready (launch verified)${NC}"
                            echo -e "  ${DIM}Command 'new-${bench}-project' should now be available${NC}"
                            ((success_count++))
                        else
                            log "ERROR: Setup script failed for $bench"
                            echo -e "  ${RED}✗ Setup script failed${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                    else
                        # No setup.sh — try inline setup: look for build-layer.sh
                        local build_script=""
                        if [ -f "$full_bench_path/scripts/build-layer.sh" ]; then
                            build_script="$full_bench_path/scripts/build-layer.sh"
                        elif [ -f "$full_bench_path/build-layer.sh" ]; then
                            build_script="$full_bench_path/build-layer.sh"
                        fi

                        if [ -n "$build_script" ]; then
                            log "No setup.sh found, running build-layer.sh inline for $bench"
                            echo -e "  ${YELLOW}No setup.sh — building bench image...${NC}"

                            (
                                cd "$(dirname "$build_script")" && bash "$build_script" >> "$LOG_FILE" 2>&1
                                echo $? > /tmp/setup_status_$$
                            ) &
                            local build_pid=$!
                            show_spinner $build_pid "Building $bench image" "$BENCH_BUILD_TIMEOUT_SECONDS" build

                            local build_status=$(cat /tmp/setup_status_$$ 2>/dev/null || echo "1")
                            rm -f /tmp/setup_status_$$

                            if [ "$build_status" -eq 0 ]; then
                                log "Successfully built image for $bench"
                                echo -e "  ${GREEN}✓ Image built for $bench${NC}"
                                ((success_count++))
                            else
                                log "ERROR: build-layer.sh failed for $bench"
                                echo -e "  ${RED}✗ Image build failed for $bench${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            # No setup.sh and no build-layer.sh — repo is cloned, that's sufficient
                            log "No setup.sh or build-layer.sh for $bench — repo cloned, ready for VS Code"
                            echo -e "  ${GREEN}✓ $bench repo is up to date${NC}"
                            echo -e "  ${DIM}Open in VS Code with Dev Containers to complete setup${NC}"
                            ((success_count++))
                        fi
                    fi
                    echo ""
                else
                    # Install from scratch (or fetch if directory exists)
                    echo -e "${BOLD}${CYAN}▶ Installing: $bench${NC}"

                    # Get bench info from config
                    if [ -f "$config_file" ]; then
                        local bench_url=$(jq -r --arg name "$bench" '.benches[$name].url // ""' "$config_file")
                        local bench_path=$(jq -r --arg name "$bench" '.benches[$name].path // $name' "$config_file")
                        local full_bench_path="$script_dir/../$bench_path"

                        if [ -n "$bench_url" ] && [ "$bench_url" != "null" ]; then
                            # Check if directory already exists
                            if [ -d "$full_bench_path" ]; then
                                # Directory exists - check if it has git
                                if [ -d "$full_bench_path/.git" ] || [ -f "$full_bench_path/.git" ]; then
                                    # Release sources were prepared at their locked commit.
                                    if [[ "${WORKBENCHES_FROZEN:-}" == 1 ]]; then
                                        echo -e "  ${GREEN}Using frozen release source for $bench${NC}"
                                    else
                                        echo -e "  ${YELLOW}Directory exists, fetching updates from: $bench_url${NC}"
                                        log "Fetching and pulling updates for $bench from $bench_url"

                                        # Fetch and pull in background with spinner
                                        (
                                            cd "$full_bench_path" && git fetch --all >> "$LOG_FILE" 2>&1 && git pull >> "$LOG_FILE" 2>&1
                                            echo $? > /tmp/fetch_status_$$
                                        ) &
                                        local fetch_pid=$!
                                        show_spinner $fetch_pid "Updating $bench"

                                        local fetch_status=$(cat /tmp/fetch_status_$$ 2>/dev/null || echo "1")
                                        rm -f /tmp/fetch_status_$$

                                        if [ "$fetch_status" -eq 0 ]; then
                                            log "Successfully fetched and pulled updates for $bench"
                                            echo -e "  ${GREEN}✓ Successfully updated to latest version${NC}"
                                        else
                                            log "ERROR: Failed to fetch/pull updates for $bench"
                                            echo -e "  ${RED}✗ Failed to fetch updates${NC}"
                                            failed_components[$active_component]=true; ((fail_count++))
                                            echo ""
                                            continue
                                        fi
                                    fi
                                else
                                    # Directory exists but no git - check if safe to replace
                                    check_dir_safe_to_replace "$full_bench_path" "$bench_url"
                                    local safe_status=$?

                                    if [ $safe_status -eq 0 ] || [ $safe_status -eq 10 ]; then
                                        # Safe to proceed - either remove+clone or clone alongside
                                        if [ $safe_status -eq 0 ]; then
                                            # Empty or only temp files - remove and clone
                                            echo -e "  ${YELLOW}Directory is empty/has only temp files. Removing and cloning...${NC}"
                                            log "Removing safe-to-replace directory: $full_bench_path"
                                            rm -rf "$full_bench_path"
                                        else
                                            # Has files but no conflicts - clone alongside
                                            echo -e "  ${YELLOW}Directory has files but no conflicts. Cloning alongside...${NC}"
                                            log "Cloning alongside existing files: $full_bench_path"
                                        fi

                                        # Now clone
                                        echo -e "  ${YELLOW}Cloning from: $bench_url${NC}"
                                        log "Cloning $bench from $bench_url"

                                        # Clone in background with spinner
                                        (
                                            workbenches_clone "$bench_url" "$full_bench_path" >> "$LOG_FILE" 2>&1
                                            echo $? > /tmp/clone_status_$$
                                        ) &
                                        local clone_pid=$!
                                        show_spinner $clone_pid "Cloning $bench"

                                        local clone_status=$(cat /tmp/clone_status_$$ 2>/dev/null || echo "1")
                                        rm -f /tmp/clone_status_$$

                                        if [ "$clone_status" -ne 0 ]; then
                                            log "ERROR: Failed to clone $bench"
                                            echo -e "  ${RED}✗ Failed to clone $bench${NC}"
                                            failed_components[$active_component]=true; ((fail_count++))
                                            echo ""
                                            continue
                                        fi
                                        log "Successfully cloned $bench"
                                        echo -e "  ${GREEN}✓ Successfully cloned $bench${NC}"
                                    else
                                        # Directory has real files - cannot safely proceed
                                        echo -e "  ${RED}✗ Directory exists but is not a git repository${NC}"
                                        log "ERROR: $full_bench_path exists but has no .git directory"
                                        echo -e "  ${YELLOW}⚠ Cannot safely clone - directory may contain important files${NC}"
                                        echo ""
                                        echo -e "  ${CYAN}To resolve, manually:${NC}"
                                        echo -e "  ${DIM}1. Backup any important files from: $full_bench_path${NC}"
                                        echo -e "  ${DIM}2. Remove the directory: rm -rf $full_bench_path${NC}"
                                        echo -e "  ${DIM}3. Run this setup again${NC}"
                                        echo ""
                                        echo -e "  ${DIM}Or initialize as git repo:${NC}"
                                        echo -e "  ${DIM}cd $full_bench_path && git init && git remote add origin $bench_url && git fetch && git checkout -f origin/main${NC}"
                                        echo ""
                                        failed_components[$active_component]=true; ((fail_count++))
                                        echo ""
                                        continue
                                    fi
                                fi
                            else
                                # Directory doesn't exist, clone it
                                echo -e "  ${YELLOW}Cloning from: $bench_url${NC}"
                                log "Cloning $bench from $bench_url"

                                # Clone in background with spinner
                                (
                                    workbenches_clone "$bench_url" "$full_bench_path" >> "$LOG_FILE" 2>&1
                                    echo $? > /tmp/clone_status_$$
                                ) &
                                local clone_pid=$!
                                show_spinner $clone_pid "Cloning $bench"

                                local clone_status=$(cat /tmp/clone_status_$$ 2>/dev/null || echo "1")
                                rm -f /tmp/clone_status_$$

                                if [ "$clone_status" -ne 0 ]; then
                                    log "ERROR: Failed to clone $bench"
                                    echo -e "  ${RED}✗ Failed to clone $bench${NC}"
                                    failed_components[$active_component]=true; ((fail_count++))
                                    echo ""
                                    continue
                                fi
                                log "Successfully cloned $bench"
                                echo -e "  ${GREEN}✓ Successfully cloned $bench${NC}"
                            fi

                            # At this point, the repo is ready (either cloned or fetched)
                            # Check for and run setup script
                            local setup_script="$script_dir/../$bench_path/setup.sh"
                            if [ -f "$setup_script" ]; then
                                echo -e "  ${YELLOW}Running setup script...${NC}"
                                echo -e "  ${DIM}This may take several minutes...${NC}"
                                log "Running setup script for $bench"

                                # Run setup in background with spinner (cd to bench dir first)
                                (
                                    python3 "$script_dir/setup-bench-runtime.py" --bench "$bench" --setup "$setup_script" >> "$LOG_FILE" 2>&1
                                    echo $? > /tmp/setup_status_$$
                                ) &
                                local setup_pid=$!
                                show_spinner $setup_pid "Setting up $bench" "$BENCH_BUILD_TIMEOUT_SECONDS" build

                                local setup_status=$(cat /tmp/setup_status_$$ 2>/dev/null || echo "1")
                                rm -f /tmp/setup_status_$$

                                if [ "$setup_status" -eq 0 ]; then
                                    log "Successfully set up $bench"
                                    echo -e "  ${GREEN}✓ $bench is ready (launch verified)${NC}"
                                    ((success_count++))
                                else
                                    log "ERROR: Setup failed for $bench"
                                    echo -e "  ${YELLOW}⚠ Setup failed${NC}"
                                    echo -e "  ${DIM}Inspect the build log and rerun workBenches setup after stopping this bench; Wave will display a repair command if needed.${NC}"
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            else
                                # No setup.sh — try inline: build-layer.sh
                                local build_script=""
                                if [ -f "$full_bench_path/scripts/build-layer.sh" ]; then
                                    build_script="$full_bench_path/scripts/build-layer.sh"
                                elif [ -f "$full_bench_path/build-layer.sh" ]; then
                                    build_script="$full_bench_path/build-layer.sh"
                                fi

                                if [ -n "$build_script" ]; then
                                    log "No setup.sh, running build-layer.sh inline for $bench"
                                    echo -e "  ${YELLOW}Building bench image...${NC}"

                                    (
                                        cd "$(dirname "$build_script")" && bash "$build_script" >> "$LOG_FILE" 2>&1
                                        echo $? > /tmp/setup_status_$$
                                    ) &
                                    local build_pid=$!
                                    show_spinner $build_pid "Building $bench image" "$BENCH_BUILD_TIMEOUT_SECONDS" build

                                    local build_status=$(cat /tmp/setup_status_$$ 2>/dev/null || echo "1")
                                    rm -f /tmp/setup_status_$$

                                    if [ "$build_status" -eq 0 ]; then
                                        log "Successfully built image for $bench"
                                        echo -e "  ${GREEN}✓ Image built for $bench${NC}"
                                        ((success_count++))
                                    else
                                        log "ERROR: build-layer.sh failed for $bench"
                                        echo -e "  ${YELLOW}⚠ Image build failed${NC}"
                                        echo -e "  ${DIM}You may need to run manually: $build_script${NC}"
                                        ((success_count++))
                                    fi
                                else
                                    echo -e "  ${GREEN}✓ $bench cloned and ready${NC}"
                                    echo -e "  ${DIM}Open in VS Code with Dev Containers to complete setup${NC}"
                                    ((success_count++))
                                fi
                            fi
                        else
                            echo -e "  ${RED}✗ No repository URL found for $bench${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                    else
                        echo -e "  ${RED}✗ Config file not found${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    echo ""
                fi
            fi
        fi
    done

    # Process AI items
    for item in "${ai_items[@]}"; do
        if [[ "$item" == separator* ]]; then
            continue
        fi

        if [[ "${component_checked[$item]}" == true && -n "${component_action[$item]}" ]]; then
            any_selected=true
            active_component="$item"
            local desc="${component_description[$item]}"
            local action="${component_action[$item]}"

            # Handle uninstallation
            if [[ "$action" == "uninstall" ]]; then
                echo -e "${BOLD}${CYAN}▶ Uninstalling: $desc${NC}"

                if uninstall_component "$item"; then
                    ((success_count++))
                else
                    failed_components[$active_component]=true; ((fail_count++))
                fi
                echo ""
                continue
            fi

            # Handle installation or update
            local status="${component_status[$item]}"
            local is_installed=false
            [[ "$status" == "installed" || "$status" == "needs creds" ]] && is_installed=true

            if [ "$is_installed" = true ]; then
                echo -e "${BOLD}${CYAN}▶ Checking for updates: $desc${NC}"
            else
                echo -e "${BOLD}${CYAN}▶ Installing: $desc${NC}"
            fi

            case "$item" in
                claude_cli)
                    if [ "$is_installed" = true ]; then
                        echo -e "  ${YELLOW}Checking Claude Code CLI version...${NC}"
                        echo -e "  ${DIM}Claude CLI auto-updates in the background (native installer)${NC}"
                        echo -e "  ${GREEN}✓ Claude Code CLI is up to date${NC}"
                        ((success_count++))
                    else
                        echo -e "  ${YELLOW}Installing Claude Code CLI (native installer)...${NC}"
                        echo -e "  ${DIM}This may take a few minutes...${NC}"
                        echo -e "  ${BOLD}${RED}Please do not interrupt the installation (Ctrl+C)${NC}"
                        log "Starting Claude CLI installation via native installer"

                        # Install Claude Code CLI via native installer (npm method is deprecated)
                        # Native installer: no Node.js dependency, auto-updates, installs to ~/.local/bin
                        trap 'exit 130' INT
                        (
                            curl -fsSL https://claude.ai/install.sh | bash >> "$LOG_FILE" 2>&1
                        ) &
                        local install_pid=$!

                        if show_spinner $install_pid "Installing Claude CLI" 180; then
                            trap 'exit 130' INT
                            log "Claude CLI installed successfully via native installer"
                            echo -e "  ${GREEN}✓ Claude Code CLI installed${NC}"
                            echo -e "  ${DIM}Run 'claude' to start using it${NC}"
                            ((success_count++))
                        else
                            trap 'exit 130' INT
                            log "ERROR: Claude CLI installation failed"
                            echo -e "  ${RED}✗ Failed to install Claude Code CLI${NC}"
                            echo -e "  ${DIM}Manual install: curl -fsSL https://claude.ai/install.sh | bash${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                    fi
                    ;;

                copilot_cli)
                    if command -v npm &> /dev/null; then
                        if [ "$is_installed" = true ]; then
                            echo -e "  ${YELLOW}Checking for Copilot CLI updates...${NC}"
                            if npm_update_tool "@github/copilot" "GitHub Copilot CLI"; then
                                ((success_count++))
                            else
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            echo -e "  ${YELLOW}Installing GitHub Copilot CLI...${NC}"
                            if npm install -g @github/copilot; then
                                echo -e "  ${GREEN}✓ GitHub Copilot CLI installed${NC}"
                                ((success_count++))
                            else
                                echo -e "  ${RED}✗ Failed to install GitHub Copilot CLI${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        fi
                    else
                        echo -e "  ${RED}✗ npm not found - Node.js required${NC}"
                        echo -e "  ${DIM}Install Node.js: https://nodejs.org/${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    ;;

                codex_cli)
                    if command -v npm &> /dev/null; then
                        # Check Node.js version
                        local node_version=$(node --version 2>/dev/null | cut -d'v' -f2 | cut -d'.' -f1)
                        if [ -n "$node_version" ] && [ "$node_version" -ge 18 ]; then
                            if [ "$is_installed" = true ]; then
                                echo -e "  ${YELLOW}Checking for Codex CLI updates...${NC}"
                                if npm_update_tool "@openai/codex" "Codex CLI"; then
                                    ((success_count++))
                                else
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            else
                                echo -e "  ${YELLOW}Installing OpenAI Codex CLI...${NC}"
                                if npm install -g @openai/codex; then
                                    echo -e "  ${GREEN}✓ OpenAI Codex CLI installed${NC}"
                                    ((success_count++))
                                else
                                    echo -e "  ${RED}✗ Failed to install Codex CLI${NC}"
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            fi
                        else
                            echo -e "  ${RED}✗ Node.js 18+ required (current: v$node_version)${NC}"
                            echo -e "  ${DIM}Recommended: Node.js 24+${NC}"
                            echo -e "  ${DIM}Install/Update Node.js: https://nodejs.org/${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                    else
                        echo -e "  ${RED}✗ npm not found - Node.js required${NC}"
                        echo -e "  ${DIM}Install Node.js 24+: https://nodejs.org/${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    ;;

                antigravity_cli)
                    if [ "$is_installed" = true ]; then
                        echo -e "  ${GREEN}✓ Antigravity CLI is already installed${NC}"
                        echo -e "  ${DIM}Antigravity CLI self-updates during regular runs${NC}"
                        ((success_count++))
                    else
                        echo -e "  ${YELLOW}Installing Antigravity CLI...${NC}"
                        echo -e "  ${DIM}This installs the 'agy' command from antigravity.google${NC}"
                        echo -e "  ${BOLD}${RED}Please do not interrupt the installation (Ctrl+C)${NC}"
                        log "Starting Antigravity CLI installation via official installer"

                        trap 'exit 130' INT
                        (
                            curl -fsSL https://antigravity.google/cli/install.sh | bash >> "$LOG_FILE" 2>&1
                        ) &
                        local install_pid=$!

                        if show_spinner $install_pid "Installing Antigravity CLI" 180; then
                            trap 'exit 130' INT
                            export PATH="$HOME/.local/bin:$PATH"
                            if command -v agy &> /dev/null; then
                                log "Antigravity CLI installed successfully"
                                echo -e "  ${GREEN}✓ Antigravity CLI installed${NC}"
                                echo -e "  ${DIM}Run 'agy' to start using it${NC}"
                                ((success_count++))
                            else
                                log "ERROR: Antigravity CLI installer completed but agy is not on PATH"
                                echo -e "  ${RED}✗ Antigravity CLI installed but 'agy' is not on PATH${NC}"
                                echo -e "  ${DIM}Add ~/.local/bin to PATH or run: ~/.local/bin/agy${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            trap 'exit 130' INT
                            log "ERROR: Antigravity CLI installation failed"
                            echo -e "  ${RED}✗ Failed to install Antigravity CLI${NC}"
                            echo -e "  ${DIM}Manual install: curl -fsSL https://antigravity.google/cli/install.sh | bash${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                    fi
                    ;;

                opencode_cli)
                    if [ "$is_installed" = true ]; then
                        echo -e "  ${GREEN}✓ OpenCode CLI is installed${NC}"
                        ((success_count++))
                    elif command -v npm &>/dev/null && npm install -g opencode-ai; then
                        echo -e "  ${GREEN}✓ OpenCode CLI installed${NC}"
                        ((success_count++))
                    else
                        echo -e "  ${RED}✗ Failed to install OpenCode CLI${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    ;;

                pi_cli)
                    if [ "$is_installed" = true ]; then
                        echo -e "  ${GREEN}✓ Pi Coding Agent is installed${NC}"
                        ((success_count++))
                    elif [[ -x /usr/bin/npm ]] && /usr/bin/npm install -g --ignore-scripts @earendil-works/pi-coding-agent; then
                        echo -e "  ${GREEN}✓ Pi Coding Agent installed${NC}"
                        ((success_count++))
                    elif command -v npm &>/dev/null && npm install -g --ignore-scripts @earendil-works/pi-coding-agent; then
                        echo -e "  ${GREEN}✓ Pi Coding Agent installed${NC}"
                        ((success_count++))
                    else
                        echo -e "  ${RED}✗ Failed to install Pi Coding Agent${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    ;;

                spec_kit)
                    echo -e "  ${YELLOW}Installing spec-kit (GitHub Spec Kit)...${NC}"
                    # Check for uv
                    if ! command -v uvx &> /dev/null; then
                        echo -e "  ${YELLOW}Installing uv package manager...${NC}"
                        echo -e "  ${DIM}This may take a minute...${NC}"
                        log "Starting uv installation"

                        # Install uv in background with spinner
                        (
                            curl -LsSf https://astral.sh/uv/install.sh 2>&1 | sh >> "$LOG_FILE" 2>&1
                            echo $? > /tmp/uv_install_status_$$
                        ) &
                        local uv_pid=$!
                        show_spinner $uv_pid "Installing uv"

                        local uv_status=$(cat /tmp/uv_install_status_$$ 2>/dev/null || echo "1")
                        rm -f /tmp/uv_install_status_$$

                        if [ "$uv_status" -eq 0 ]; then
                            log "uv installed successfully"
                            # Source shell config to pick up PATH changes
                            if [ -n "$ZSH_VERSION" ]; then
                                source "$HOME/.zshrc" 2>/dev/null || export PATH="$HOME/.local/bin:$PATH"
                            elif [ -n "$BASH_VERSION" ]; then
                                source "$HOME/.bashrc" 2>/dev/null || export PATH="$HOME/.local/bin:$PATH"
                            else
                                export PATH="$HOME/.local/bin:$PATH"
                            fi
                        else
                            log "ERROR: uv installation failed"
                            echo -e "  ${RED}✗ uv installation failed${NC}"
                        fi
                    fi

                    if command -v uv &> /dev/null; then
                        # Install spec-kit persistently
                        if uv tool install specify-cli --from git+https://github.com/github/spec-kit.git &> /dev/null; then
                            echo -e "  ${GREEN}✓ spec-kit installed${NC}"
                            ((success_count++))
                        else
                            echo -e "  ${RED}✗ Failed to install spec-kit${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                    else
                        echo -e "  ${RED}✗ uv installation failed${NC}"
                        echo -e "  ${DIM}Try manually: curl -LsSf https://astral.sh/uv/install.sh | sh${NC}"
                        echo -e "  ${DIM}Then restart your shell or run: source ~/.zshrc${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    ;;

                openspec)
                    if command -v npm &> /dev/null; then
                        if [ "$is_installed" = true ]; then
                            echo -e "  ${YELLOW}Checking for OpenSpec updates...${NC}"
                            if npm_update_tool "@fission-ai/openspec" "OpenSpec"; then
                                ((success_count++))
                            else
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            echo -e "  ${YELLOW}Installing OpenSpec...${NC}"
                            if npm install -g @fission-ai/openspec@latest; then
                                echo -e "  ${GREEN}✓ OpenSpec installed${NC}"
                                ((success_count++))
                            else
                                echo -e "  ${RED}✗ Failed to install OpenSpec${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        fi
                    else
                        echo -e "  ${RED}✗ npm not found - Node.js required${NC}"
                        echo -e "  ${DIM}Install Node.js: https://nodejs.org/${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                    ;;
            esac
            echo ""
        fi
    done

    # Process tool items
    for item in "${tool_items[@]}"; do
        if [[ "${component_checked[$item]}" == true && -n "${component_action[$item]}" ]]; then
            any_selected=true
            active_component="$item"
            local desc="${component_description[$item]}"
            local action="${component_action[$item]}"
            local status="${component_status[$item]}"
            local is_installed=false
            [[ "$status" == "installed" || "$status" == "needs creds" ]] && is_installed=true

            if [[ "$item" == ai_accounts ]]; then continue; fi
            if [[ "$item" == host_shell || "$item" == workspace_repo ]]; then
                local optional_status=0
                if [[ "$item" == host_shell ]]; then
                    "$SCRIPT_DIR/setup-shell.sh" || optional_status=$?
                else
                    log "WORKSPACE REPOSITORY"
                    { "$SCRIPT_DIR/setup-estate-commands.sh" && "$SCRIPT_DIR/setup-workspace-repo.sh"; } 2>&1 | tee -a "$LOG_FILE"
                    optional_status=${PIPESTATUS[0]}
                fi
                setup_propagate_cancel "$optional_status"
                if [[ "$optional_status" -eq 0 ]]; then ((success_count++)); else failed_components[$active_component]=true; ((fail_count++)); fi
                continue
            fi

            # Handle uninstallation
            if [[ "$action" == "uninstall" ]]; then
                echo -e "${BOLD}${CYAN}▶ Uninstalling: $desc${NC}"
                if uninstall_component "$item"; then
                    ((success_count++))
                else
                    failed_components[$active_component]=true; ((fail_count++))
                fi
                echo ""
                continue
            fi

            if [ "$is_installed" = true ]; then
                echo -e "${BOLD}${CYAN}▶ Checking: $desc${NC}"
                echo -e "  ${GREEN}✓ $desc is already installed${NC}"
                ((success_count++))
                echo ""
                continue
            fi

            # Handle installation
            if [ "$item" = "amnezia_vpn" ] || [ "$item" = "0dcloud_vpn" ]; then
                echo -e "${BOLD}${CYAN}▶ Configuring: $desc${NC}"
                if [ -x "$script_dir/setup-vpn.sh" ]; then
                    local vpn_target="amnezia"
                    local vpn_message="Installing/checking AmneziaVPN..."
                    if [ "$item" = "0dcloud_vpn" ]; then
                        vpn_target="0dcloud"
                        vpn_message="Installing/checking 0dcloud and patching TUN MTU..."
                    fi

                    echo -e "  ${YELLOW}${vpn_message}${NC}"
                    if "$script_dir/setup-vpn.sh" "$vpn_target"; then
                        echo -e "  ${GREEN}✓ $desc setup completed${NC}"
                        ((success_count++))
                    else
                        echo -e "  ${YELLOW}⚠ $desc setup needs attention${NC}"
                        echo -e "  ${DIM}See docs/vpn-setup.md for manual install steps${NC}"
                        failed_components[$active_component]=true; ((fail_count++))
                    fi
                else
                    echo -e "  ${RED}✗ setup-vpn.sh not found${NC}"
                    failed_components[$active_component]=true; ((fail_count++))
                fi
                echo ""
                continue
            fi

            if [ "$is_installed" = true ]; then
                echo -e "${BOLD}${CYAN}▶ Checking: $desc${NC}"
                echo -e "  ${GREEN}✓ $desc is already installed${NC}"
                ((success_count++))
            else
                echo -e "${BOLD}${CYAN}▶ Installing: $desc${NC}"

                case "$item" in
                    opencode_desktop)
                        bash "$script_dir/setup-windows-tools.sh" opencode_desktop 2>&1 | tee -a "$LOG_FILE"
                        local desktop_status=${PIPESTATUS[0]}
                        setup_propagate_cancel "$desktop_status"
                        if [[ "$desktop_status" -eq 0 ]]; then
                            ((success_count++))
                        else
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                        ;;
                    vscode)
                        # Check if running in WSL
                        if [ -n "$WSL_DISTRO_NAME" ] || grep -qi microsoft /proc/version 2>/dev/null; then
                            if [ -f "$script_dir/setup-windows-tools.sh" ]; then
                                if bash "$script_dir/setup-windows-tools.sh" vscode; then
                                    ((success_count++))
                                else
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            else
                                echo -e "  ${RED}✗ setup-windows-tools.sh not found${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            echo -e "  ${YELLOW}Installing Visual Studio Code for Linux...${NC}"
                            if command -v snap &> /dev/null; then
                                if sudo snap install code --classic; then
                                    echo -e "  ${GREEN}✓ VS Code installed via snap${NC}"
                                    ((success_count++))
                                else
                                    echo -e "  ${RED}✗ Failed to install VS Code${NC}"
                                    echo -e "  ${DIM}Visit: https://code.visualstudio.com/${NC}"
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            else
                                echo -e "  ${YELLOW}snap not available${NC}"
                                echo -e "  ${DIM}Manual install: https://code.visualstudio.com/${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        fi
                        ;;
                    warp)
                        # Check if running in WSL
                        if [ -n "$WSL_DISTRO_NAME" ] || grep -qi microsoft /proc/version 2>/dev/null; then
                            if [ -f "$script_dir/setup-windows-tools.sh" ]; then
                                if bash "$script_dir/setup-windows-tools.sh" warp; then
                                    ((success_count++))
                                else
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            else
                                echo -e "  ${RED}✗ setup-windows-tools.sh not found${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            echo -e "  ${YELLOW}Installing Warp Terminal for Linux...${NC}"
                            echo -e "  ${DIM}Visit: https://warp.dev${NC}"
                            echo -e "  ${YELLOW}Download and install .deb package from website${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                        ;;
                    wave)
                        # Check if running in WSL
                        if [ -n "$WSL_DISTRO_NAME" ] || grep -qi microsoft /proc/version 2>/dev/null; then
                            if [ -f "$script_dir/setup-windows-tools.sh" ]; then
                                if bash "$script_dir/setup-windows-tools.sh" wave; then
                                    ((success_count++))
                                else
                                    failed_components[$active_component]=true; ((fail_count++))
                                fi
                            else
                                echo -e "  ${RED}✗ setup-windows-tools.sh not found${NC}"
                                failed_components[$active_component]=true; ((fail_count++))
                            fi
                        else
                            echo -e "  ${YELLOW}Installing Wave Terminal for Linux...${NC}"
                            echo -e "  ${DIM}Visit: https://waveterm.dev${NC}"
                            echo -e "  ${YELLOW}Download and install from website${NC}"
                            failed_components[$active_component]=true; ((fail_count++))
                        fi
                        ;;
                esac
            fi
            echo ""
        fi
    done

    # Verify selected applications against fresh installation evidence. A
    # successful installer exit alone must never report a missing tool as ready.
    setup_install_phase 'Verifying selected components'
    refresh_component_statuses
    local verified_item final_status
    for verified_item in "${!component_action[@]}"; do
        [[ "${component_checked[$verified_item]}" == true ]] || continue
        [[ "$verified_item" != host_shell && "$verified_item" != workspace_repo && "$verified_item" != ai_accounts && "$verified_item" != workbenches_account ]] || continue
        final_status="${component_status[$verified_item]}"
        if [[ "${component_action[$verified_item]}" == uninstall ]]; then
            [[ "$final_status" != installed && "$final_status" != 'needs creds' && "$final_status" != 'needs check' && "$final_status" != 'needs docker' && "$final_status" != 'image only' ]] && continue
        else
            [[ "$final_status" == installed || "$final_status" == 'needs creds' ]] && continue
        fi
        echo "Needs attention: ${component_description[$verified_item]} is $final_status after ${component_action[$verified_item]}."
        if [[ "${failed_components[$verified_item]:-}" != true ]]; then
            failed_components[$verified_item]=true
            ((fail_count++))
            [[ "$success_count" -le 0 ]] || ((success_count--))
        fi
    done

    if [[ "${component_checked[ai_accounts]}" == true ]]; then
        any_selected=true
        active_component=ai_accounts
        if [[ "$fail_count" -gt 0 ]]; then
            echo "AI accounts skipped because a selected change failed. Retry account setup after resolving it."
        elif configure_selected_accounts; then
            ((success_count++))
        else
            local account_status=$?
            setup_propagate_cancel "$account_status"
            echo "AI account setup needs attention; installed tools remain available."
            failed_components[$active_component]=true; ((fail_count++))
        fi
    else
        show_pending_authentication
    fi

    if [[ "${component_checked[workbenches_account]}" == true ]]; then
        any_selected=true
        if python3 "$SCRIPT_DIR/setup-workbenches-account.py"; then
            if [[ "$(python3 "$SCRIPT_DIR/setup-workbenches-account.py" --status)" == 'signed in' ]]; then ((success_count++)); fi
        else
            local workbenches_account_status=$?
            setup_propagate_cancel "$workbenches_account_status"
            echo 'Optional openBenches account sign-in failed; retry from Requirements.'
            ((fail_count++))
        fi
    fi

    # Summary
    echo ""
    echo -e "${BOLD}${BLUE}────────────────────────────────────────────────────────────────────────────${NC}"

    if [ "$any_selected" = false ]; then
        echo -e "${YELLOW}No items were selected.${NC}"
    else
        echo -e "${BOLD}Change Summary:${NC}"
        [ $success_count -gt 0 ] && echo -e "  ${GREEN}✓ Successful: $success_count${NC}"
        [ $fail_count -gt 0 ] && echo -e "  ${RED}✗ Failed: $fail_count${NC}"

        if [ $success_count -gt 0 ] && [ $fail_count -eq 0 ]; then
            echo -e "\n${GREEN}${BOLD}✓ All selected changes completed successfully!${NC}"
        elif [ $success_count -gt 0 ]; then
            echo -e "\n${YELLOW}⚠ Some selected changes need attention.${NC}"
        elif [ $fail_count -gt 0 ]; then
            echo -e "\n${RED}✗ Selected changes did not complete.${NC}"
        else
            echo 'No changes applied; optional account setup deferred.'
        fi
    fi

    echo ""

    [[ "$fail_count" -eq 0 ]]
}

configure_selected_accounts() {
    local providers="${WORKBENCHES_SELECTED_PROVIDERS:-}" item cli choice route_file route account_status
    local -a items_needing_creds=()
    for item in claude_cli codex_cli pi_cli opencode_cli copilot_cli antigravity_cli warp wave; do
        if [[ "${component_checked[$item]}" == true && "${component_action[$item]}" =~ ^(install|update)$ ]]; then
            items_needing_creds+=("${item%_cli}")
        fi
    done
    if [[ -z "$providers" ]]; then
        setup_read "AI assistant (codex/claude/pi/opencode/copilot/antigravity) [codex]" choice
        cli="${choice:-codex}"
        case "$cli" in
            codex) providers=openai ;;
            opencode) providers=omniroute ;;
            claude|pi|copilot|antigravity) providers="$cli" ;;
            *) echo "Unknown AI assistant; account setup stopped."; return 1 ;;
        esac
        items_needing_creds+=("$cli")
    fi
    export WORKBENCHES_SELECTED_PROVIDERS="$providers"
    route_file="$(mktemp)" || return 1
    WORKBENCHES_AUTH_ROUTE= WORKBENCHES_AUTH_ROUTE_FILE="$route_file" \
        "$SCRIPT_DIR/setup-ai-profiles.sh" --interactive
    account_status=$?
    route="$(cat "$route_file")"
    rm -f "$route_file"
    [[ "$account_status" -eq 0 ]] || return "$account_status"
    export WORKBENCHES_AUTH_ROUTE="${route%%:*}"
    if [[ "$route" == vault:* ]]; then
        export WORKBENCHES_VAULT_SERVICE="${route#vault:}"
    else
        unset WORKBENCHES_VAULT_SERVICE
    fi
    if [[ ",$providers," == *,claude,* ]] && [[ -x "$SCRIPT_DIR/setup-claude-workflows.sh" ]]; then
        "$SCRIPT_DIR/setup-claude-workflows.sh" || return "$?"
    fi
    if [[ "$WORKBENCHES_AUTH_ROUTE" == later ]]; then
        echo "Authentication pending. Select AI accounts to finish setup later."
        return 0
    fi
    if [ ${#items_needing_creds[@]} -gt 0 ]; then
        echo -e "${BOLD}${BLUE}────────────────────────────────────────────────────────────────────────────${NC}"
        echo -e "${BOLD}${YELLOW}Setting up Credentials${NC}"
        echo -e "${BOLD}${BLUE}────────────────────────────────────────────────────────────────────────────${NC}"
        echo ""


        for cli in "${items_needing_creds[@]}"; do
            case "$cli" in
                codex|claude|pi) python3 "$SCRIPT_DIR/profile_credentials.py" status "$cli" && continue ;;
                opencode) python3 "$SCRIPT_DIR/profile_credentials.py" status omniroute && continue ;;
            esac
            case "$cli" in
                codex)
                    echo -e "${CYAN}▶ Setting up Codex CLI authentication...${NC}"
                    echo ""

                    if guide_isolated_profile_logins \
                        "Codex" \
                        "${XDG_CONFIG_HOME:-$HOME/.config}/workbenches/openai-profiles.json" \
                        "pcodex"; then
                        continue
                    fi

                    # Check if already authenticated
                    if [ -f "$HOME/.codex/auth.json" ] || [ -n "$OPENAI_API_KEY" ]; then
                        echo -e "${GREEN}✓ Codex CLI already has credentials configured${NC}"
                        echo ""
                    else
                        echo -e "${YELLOW}Codex needs authentication to work.${NC}"
                        echo -e "${DIM}You can sign in with your ChatGPT account or use an API key.${NC}"
                        echo ""

                        while true; do
                            setup_read "Launch Codex authentication now? [Y/n]: " launch_codex
                            case $launch_codex in
                                [Yy]* | "" )
                                    echo ""
                                    echo -e "${YELLOW}Launching 'codex login'...${NC}"
                                    echo -e "${DIM}Follow the prompts to authenticate.${NC}"
                                    echo ""
                                    sleep 2

                                    # Launch codex login - handles authentication only
                                    if command -v codex &> /dev/null; then
                                        codex login
                                        setup_propagate_cancel "$?"
                                    fi
                                    echo ""
                                    break
                                    ;;
                                [Nn]* )
                                    echo ""
                                    echo -e "${YELLOW}Skipped. Run 'codex login' anytime to authenticate.${NC}"
                                    echo ""
                                    break
                                    ;;
                                * )
                                    echo "Please answer yes or no."
                                    ;;
                            esac
                        done
                    fi
                    ;;

                claude)
                    echo -e "${CYAN}▶ Setting up Claude CLI authentication...${NC}"
                    echo ""

                    if guide_isolated_profile_logins \
                        "Claude" \
                        "${XDG_CONFIG_HOME:-$HOME/.config}/workbenches/claude-profiles.json" \
                        "pclaude"; then
                        continue
                    fi

                    # Display important billing warning
                    echo -e "${BOLD}${YELLOW}⚠️  IMPORTANT BILLING INFORMATION${NC}"
                    echo -e "${BOLD}${BLUE}────────────────────────────────────────${NC}"
                    echo ""
                    echo -e "${YELLOW}Claude Code CLI offers TWO authentication options:${NC}"
                    echo ""
                    echo -e "${BOLD}${GREEN}1. Claude Pro/Max Subscription Login (OAuth)${NC}"
                    echo -e "   ${DIM}• Uses your Claude.ai web subscription${NC}"
                    echo -e "   ${DIM}• Included with Pro (\$20/mo) or Max (\$100/mo) plans${NC}"
                    echo -e "   ${DIM}• No additional API costs${NC}"
                    echo ""
                    echo -e "${BOLD}${CYAN}2. API Key Authentication${NC}"
                    echo -e "   ${DIM}• Uses Anthropic API credits${NC}"
                    echo -e "   ${DIM}• ${BOLD}${RED}BILLED SEPARATELY${NC}${DIM} from web subscription${NC}"
                    echo -e "   ${DIM}• Pay-per-use pricing (can be expensive)${NC}"
                    echo -e "   ${DIM}• Requires API key from console.anthropic.com${NC}"
                    echo ""
                    echo -e "${BOLD}${RED}⚠️  WARNING:${NC} ${YELLOW}API usage is NOT covered by your Claude subscription!${NC}"
                    echo -e "${DIM}Using an API key will incur separate charges based on usage.${NC}"
                    echo ""
                    echo -e "${BOLD}${BLUE}────────────────────────────────────────${NC}"
                    echo ""

                    if command -v claude &> /dev/null; then
                        # Check if already has credentials
                        if [ -f "$HOME/.claude/config.json" ] || [ -n "$ANTHROPIC_API_KEY" ]; then
                            echo -e "${GREEN}✓ Claude CLI already has credentials configured${NC}"
                            echo ""
                        else
                            echo -e "${YELLOW}To authenticate Claude CLI:${NC}"
                            echo -e "  ${BOLD}${GREEN}Recommended:${NC} Run ${CYAN}claude${NC} (uses Pro/Max subscription)${NC}"
                            echo -e "  ${DIM}Alternative: Set ANTHROPIC_API_KEY (separate billing)${NC}"
                            echo ""

                            while true; do
                                setup_read "Launch Claude CLI authentication now? [Y/n]: " launch_claude
                                case $launch_claude in
                                    [Yy]* | "" )
                                        echo ""
                                        echo -e "${YELLOW}Launching 'claude'...${NC}"
                                        echo -e "${DIM}Follow the prompts to choose your authentication method.${NC}"
                                        echo ""
                                        sleep 2

                                        # Launch claude - will prompt for authentication
                                        claude
                                        setup_propagate_cancel "$?"
                                        echo ""
                                        break
                                        ;;
                                    [Nn]* )
                                        echo ""
                                        echo -e "${YELLOW}Skipped. Run 'claude' anytime to authenticate.${NC}"
                                        echo ""
                                        break
                                        ;;
                                    * )
                                        echo "Please answer yes or no."
                                        ;;
                                esac
                            done
                        fi
                    fi
                    ;;

                antigravity)
                    echo -e "${CYAN}▶ Setting up Antigravity CLI authentication...${NC}"
                    echo ""

                    echo -e "${BOLD}${GREEN}✨ Antigravity CLI${NC}"
                    echo -e "${BOLD}${BLUE}────────────────────────────────────────${NC}"
                    echo ""
                    echo -e "${YELLOW}Antigravity CLI uses the 'agy' command.${NC}"
                    echo -e "  ${DIM}• Run agy to start the terminal UI${NC}"
                    echo -e "  ${DIM}• Sign in with your Google account or Google Cloud project when prompted${NC}"
                    echo -e "  ${DIM}• The CLI self-updates during regular runs${NC}"
                    echo ""
                    echo -e "${BOLD}${BLUE}────────────────────────────────────────${NC}"
                    echo ""

                    if command -v agy &> /dev/null; then
                        echo -e "${YELLOW}To authenticate Antigravity CLI:${NC}"
                        echo -e "  ${BOLD}${GREEN}Recommended:${NC} Run ${CYAN}agy${NC} and follow the sign-in prompts${NC}"
                        echo ""

                        while true; do
                            setup_read "Launch Antigravity CLI authentication now? [Y/n]: " launch_antigravity
                            case $launch_antigravity in
                                [Yy]* | "" )
                                    echo ""
                                    echo -e "${YELLOW}Launching 'agy'...${NC}"
                                    echo -e "${DIM}Follow the prompts to authenticate.${NC}"
                                    echo ""
                                    sleep 2

                                    agy
                                    echo ""
                                    break
                                    ;;
                                [Nn]* )
                                    echo ""
                                    echo -e "${YELLOW}Skipped. Run 'agy' anytime to authenticate.${NC}"
                                    echo ""
                                    break
                                    ;;
                                * )
                                    echo "Please answer yes or no."
                                    ;;
                            esac
                        done
                    else
                        echo -e "${YELLOW}Antigravity CLI not found. Install it first.${NC}"
                    fi
                    ;;

                opencode)
                    echo -e "${CYAN}▶ Setting up OpenCode provider authentication...${NC}"
                    if [[ "$WORKBENCHES_AUTH_ROUTE" == vault && "${WORKBENCHES_VAULT_SERVICE:-}" == azure ]] && "$SCRIPT_DIR/restore-opencode-omniroute-from-kv.sh"; then
                        echo -e "${GREEN}✓ Restored Opensoft OmniRoute authentication from approved durable storage${NC}"
                    else
                        echo -e "${YELLOW}OpenCode sign-in is needed.${NC}"
                        setup_read "Launch 'opencode auth login' now? [Y/n]: " launch_opencode
                        if [[ ! $launch_opencode =~ ^[Nn] ]]; then
                            opencode auth login
                            setup_propagate_cancel "$?"
                        else
                            echo -e "${YELLOW}Skipped. Run 'opencode auth login' anytime.${NC}"
                        fi
                    fi
                    echo ""
                    ;;

                pi)
                    echo -e "${CYAN}▶ Setting up Pi Coding Agent authentication...${NC}"
                    echo -e "${DIM}Pi credentials are isolated by canonical profile through ppi.${NC}"
                    setup_read "Launch a Pi profile login now? [Y/n]: " launch_pi
                    if [[ ! $launch_pi =~ ^[Nn] ]]; then
                        setup_read "Pi profile name or alias: " pi_profile
                        echo -e "${YELLOW}Run /login, choose a provider, verify the matching identity, then exit Pi.${NC}"
                        if command -v ppi >/dev/null 2>&1; then
                            ppi login "$pi_profile"
                            setup_propagate_cancel "$?"
                        elif [[ -x "$HOME/.local/bin/ppi" ]]; then
                            "$HOME/.local/bin/ppi" login "$pi_profile"
                            setup_propagate_cancel "$?"
                        else
                            echo -e "${YELLOW}No isolated Pi profile launcher is configured; using the standard Pi login flow.${NC}"
                            pi_command="$(command -v pi || true)"
                            [[ -n "$pi_command" ]] || pi_command="$HOME/.npm-global/bin/pi"
                            [[ -x "$pi_command" ]] || { echo -e "${RED}Pi CLI is not available.${NC}"; continue; }
                            "$pi_command"
                        fi
                    else
                        echo -e "${YELLOW}Skipped. Run 'ppi login PROFILE' anytime.${NC}"
                    fi
                    echo ""
                    ;;

                warp)
                    echo -e "${CYAN}▶ Setting up Warp account authentication...${NC}"
                    echo -e "${DIM}Warp login is optional, but required for AI and collaboration features.${NC}"
                    setup_read "Open the Warp login page now? [Y/n]: " launch_warp
                    if [[ ! $launch_warp =~ ^[Nn] ]]; then
                        if is_wsl_windows; then
                            powershell.exe -NoProfile -Command 'Start-Process "https://app.warp.dev/login"' >/dev/null 2>&1 || true
                        elif command -v xdg-open &>/dev/null; then
                            xdg-open https://app.warp.dev/login >/dev/null 2>&1 || true
                        fi
                        echo -e "${YELLOW}Complete login in Warp using the selected personal or work identity.${NC}"
                    fi
                    echo ""
                    ;;

                wave)
                    echo -e "${CYAN}▶ Setting up Wave AI credentials...${NC}"
                    echo -e "${DIM}Wave itself requires no account login. Provider keys belong in Wave's encrypted secrets store.${NC}"
                    setup_read "Open Wave's secrets UI now? [Y/n]: " launch_wave_secrets
                    if [[ ! $launch_wave_secrets =~ ^[Nn] ]]; then
                        if command -v wsh &>/dev/null; then
                            wsh secret ui || true
                        else
                            echo -e "${YELLOW}Open Wave, then choose Settings > Secrets.${NC}"
                        fi
                    fi
                    echo ""
                    ;;

                copilot)
                    echo -e "${CYAN}▶ Setting up GitHub Copilot CLI authentication...${NC}"
                    echo ""
                    if command -v copilot &> /dev/null; then
                        echo -e "${YELLOW}Run the following to authenticate:${NC}"
                        echo -e "  ${CYAN}copilot auth login${NC}"
                    fi
                    echo ""
                    ;;
            esac
        done

        echo -e "${BOLD}${BLUE}────────────────────────────────────────────────────────────────────────────${NC}"
    fi

    return 0
}

show_pending_authentication() {
    local item provider
    local -a pending=()
    for item in claude_cli codex_cli pi_cli opencode_cli; do
        [[ "${component_checked[$item]}" == true && "${component_action[$item]}" =~ ^(install|update)$ ]] || continue
        provider="${item%_cli}"
        [[ "$provider" == opencode ]] && provider=omniroute
        if ! python3 "$SCRIPT_DIR/profile_credentials.py" status "$provider"; then
            pending+=("${component_description[$item]}")
        fi
    done
    if [[ ${#pending[@]} -gt 0 ]]; then
        printf 'Authentication pending: %s. Select AI accounts to configure later.\n' "$(IFS=,; echo "${pending[*]}")"
    fi
}

guide_isolated_profile_logins() {
    local provider="$1" manifest="$2" launcher="$3"
    local profile_count name email answer

    [[ -f "$manifest" ]] || return 1
    command -v jq >/dev/null 2>&1 || return 1
    profile_count="$(jq '.profiles | length' "$manifest" 2>/dev/null)" || return 1
    [[ "$profile_count" =~ ^[0-9]+$ && "$profile_count" -gt 0 ]] || return 1
    python3 "$SCRIPT_DIR/profile_credentials.py" ready "$provider" && return 0

    echo -e "${GREEN}✓ Isolated ${provider} profiles are configured${NC}"
    jq -r '.profiles[] | "  \(.name)  <\(.email)>"' "$manifest"
    echo -e "${DIM}Each profile has its own credential home; the default login is preserved separately.${NC}"
    echo ""

    if ! command -v "$launcher" >/dev/null 2>&1 && [[ -x "$HOME/.local/bin/$launcher" ]]; then
        launcher="$HOME/.local/bin/$launcher"
    fi
    if ! command -v "$launcher" >/dev/null 2>&1; then
        echo -e "${YELLOW}Profile launcher '${launcher}' is not on PATH yet. Open a new shell, then run '${launcher} login <profile>'.${NC}"
        echo ""
        return 0
    fi

    setup_read "Walk through login for these ${provider} profiles now? [y/N]: " answer
    [[ "$answer" =~ ^[Yy] ]] || {
        echo -e "${YELLOW}Skipped. Use '${launcher} login <profile>' when ready.${NC}"
        echo ""
        return 0
    }

    while IFS=$'\t' read -r -u 3 name email; do
        python3 "$SCRIPT_DIR/profile_credentials.py" profile "$provider" "$name" && continue
        setup_read "Login ${name} (${email}) now? [y/N]: " answer
        if [[ "$answer" =~ ^[Yy] ]]; then
            "$launcher" login "$name"
            setup_propagate_cancel "$?"
            echo ""
        fi
    done 3< <(jq -r '.profiles[] | [.name, .email] | @tsv' "$manifest")
    return 0
}

# Install Node.js using recommended method
install_nodejs() {
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${BLUE}  Installing Node.js${NC}"
    echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════${NC}"
    echo ""

    # Detect OS and install Node.js
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS=$ID
    else
        OS=$(uname -s)
    fi

    case "$OS" in
        ubuntu|debian|pop)
            echo -e "${CYAN}Installing Node.js via NodeSource repository...${NC}"
            echo ""
            # Install Node.js 24.x LTS
            if curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash - && \
               sudo apt-get install -y nodejs; then
                echo ""
                echo -e "${GREEN}✓ Node.js installed successfully!${NC}"
                local installed_version=$(node --version 2>/dev/null)
                echo -e "  Version: ${installed_version}"
                return 0
            else
                echo -e "${RED}✗ Failed to install Node.js${NC}"
                return 1
            fi
            ;;
        fedora|rhel|centos)
            echo -e "${CYAN}Installing Node.js via NodeSource repository...${NC}"
            echo ""
            if curl -fsSL https://rpm.nodesource.com/setup_24.x | sudo bash - && \
               sudo yum install -y nodejs; then
                echo ""
                echo -e "${GREEN}✓ Node.js installed successfully!${NC}"
                return 0
            else
                echo -e "${RED}✗ Failed to install Node.js${NC}"
                return 1
            fi
            ;;
        arch|endeavouros|manjaro|omarchy)
            sudo pacman -S --needed nodejs npm
            return $?
            ;;
        alpine)
            echo -e "${CYAN}Installing Node.js via apk...${NC}"
            if sudo apk add nodejs npm; then
                echo -e "${GREEN}✓ Node.js installed successfully!${NC}"
                return 0
            else
                echo -e "${RED}✗ Failed to install Node.js${NC}"
                return 1
            fi
            ;;
        Darwin|darwin|macos)
            echo -e "${CYAN}Installing Node.js via Homebrew...${NC}"
            if command -v brew &> /dev/null; then
                if brew install node; then
                    echo -e "${GREEN}✓ Node.js installed successfully!${NC}"
                    return 0
                else
                    echo -e "${RED}✗ Failed to install Node.js${NC}"
                    return 1
                fi
            else
                echo -e "${RED}Homebrew not found.${NC}"
                echo -e "Install Homebrew first: ${BLUE}https://brew.sh${NC}"
                return 1
            fi
            ;;
        *)
            echo -e "${YELLOW}Unknown OS: $OS${NC}"
            echo -e "Please install Node.js manually from: ${BLUE}https://nodejs.org/${NC}"
            return 1
            ;;
    esac
}

# Update failures must preserve the failure status and the installed CLI.
# After moving from a system prefix, install into the new user prefix instead
# of reporting an empty npm update there as an update of the system package.
npm_update_tool() {
    local package="$1" label="$2" output status
    if [[ "${WORKBENCHES_NPM_PREFIX_CHANGED:-}" == 1 ]]; then
        output="$(npm install -g "$package" 2>&1)"
    else
        output="$(npm update -g "$package" 2>&1)"
    fi
    status=$?
    setup_propagate_cancel "$status"
    if [[ "$status" != 0 ]]; then
        log "ERROR: $label npm update failed (exit $status)"
        echo -e "  ${RED}✗ $label update failed (exit $status). Retry with: npm update -g $package${NC}"
        return "$status"
    fi
    if [[ "$output" == *"up to date"* || "$output" == *unchanged* ]]; then
        echo -e "  ${GREEN}✓ $label is already up to date${NC}"
    else
        echo -e "  ${GREEN}✓ $label updated${NC}"
    fi
}

# Node is only needed for selected npm-based installs/updates.
check_and_install_dependencies() {
    ensure_setup_dependencies || exit "$?"
}

ensure_selected_dependencies() {
    local item needs_node=false choice major minor
    for item in codex_cli copilot_cli pi_cli openspec; do
        if [[ "${component_checked[$item]}" == true && "${component_action[$item]}" =~ ^(install|update)$ ]]; then needs_node=true; fi
    done
    [[ "$needs_node" == true ]] || return 0
    IFS=. read -r major minor _ <<< "$(node --version 2>/dev/null)"
    major="${major#v}"
    if ! { [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] && (( major > 20 || (major == 20 && minor >= 19) )) && command -v npm >/dev/null 2>&1; }; then
        echo "The selected tools require Node.js 20.19+ and npm."
        setup_read "Install/update Node.js now? [y/N]" choice
        [[ "${choice,,}" == y || "${choice,,}" == yes ]] || exit 130
        install_nodejs || { setup_propagate_cancel "$?"; exit 1; }
    fi
    IFS=. read -r major minor _ <<< "$(node --version 2>/dev/null)"; major="${major#v}"
    [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] && (( major > 20 || (major == 20 && minor >= 19) )) && command -v npm >/dev/null 2>&1 || exit 1
    # The root launcher exports the chosen location to all child installers.
    if [[ "${1:-}" != --dependencies-plan ]]; then
        ensure_npm_install_location || exit "$?"
        persist_npm_user_path
    fi
}

save_selection() {
    local item action
    local -a rows=()
    for item in "${!component_checked[@]}"; do
        if [[ "${component_checked[$item]}" == true ]]; then
            action="${component_action[$item]}"
            [[ -n "$action" ]] || continue
            rows+=("$item" "$action")
        fi
    done
    python3 - "$selection_file" "${rows[@]}" <<'PLAN'
import json, os, pathlib, sys
os.umask(0o077)
path = pathlib.Path(sys.argv[1])
# Root setup creates this temporary file; never follow a caller's symlink.
fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
with os.fdopen(fd, 'w') as stream:
    json.dump({'schemaVersion': 1, 'components': [{'key': key, 'action': action}
              for key, action in zip(sys.argv[2::2], sys.argv[3::2])]}, stream)
PLAN
}

load_selection() {
    local item action rows
    rows="$(python3 "$SCRIPT_DIR/setup_selection.py" rows "$selection_file")" || exit "$?"
    for item in "${!component_checked[@]}"; do component_checked[$item]=false; done
    while IFS=$'\t' read -r item action; do
        [[ -n "$item" ]] || continue
        component_checked[$item]=true
        component_action[$item]="$action"
    done <<< "$rows"
}

# Main function
main() {
    log "Main function started"
    local mode=interactive selection_file=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --select-only|--apply-plan|--dependencies-plan) mode="$1"; selection_file="$2"; shift 2 ;;
            *) echo "Unknown setup option: $1" >&2; exit 2 ;;
        esac
    done

    ensure_setup_platform || return "$?"
    if [[ ( "$mode" == interactive || "$mode" == --select-only ) && -t 0 && -t 1 ]]; then
        status_async_ui=true
        init_components --loading
        setup_os_label="$(workbenches_setup_os)"
        initialize_loading_statuses
        status_checks_running=true
        # Draw before Docker, tool activation, jq, or Python can run.
        draw_ui
        trap 'stop_status_loader; printf "%b" "$SHOW_CURSOR"' EXIT
        start_status_loader
    else
        ensure_workstation_requirements || return "$?"
        init_components
        if [[ "$mode" != --dependencies-plan ]]; then load_statuses; fi
    fi
    if [[ "$mode" == --apply-plan || "$mode" == --dependencies-plan ]]; then
        load_selection
        if [[ "$mode" == --apply-plan ]] && workbenches_release_checkout; then
            export WORKBENCHES_FROZEN=1
            python3 "$SCRIPT_DIR/release-workbenches.py" prepare --selection "$selection_file" || return "$?"
        fi
        ensure_selected_dependencies "$mode"
        if [[ "$mode" == --apply-plan ]]; then process_selections || return "$?"; fi
        return
    fi

    # Main loop
    log "Entering main UI loop"

    # The asynchronous path already painted before starting discovery.
    [[ "$status_async_ui" == true ]] || draw_ui

    # Store initial state
    local prev_sel=$current_selection
    local prev_sect=$CURRENT_SECTION
    local prev_state=$(get_checked_state)

    while true; do
        handle_input
        local result=$?
        poll_status_loader

        # Render changed state; draw_ui commits only the lines that differ.
        local current_state=$(get_checked_state)

        # Check if anything changed (selection or checkboxes)
        if [[ "$status_ui_dirty" == true ]] || [ $current_selection -ne $prev_sel ] || [ $CURRENT_SECTION -ne $prev_sect ] || [ "$current_state" != "$prev_state" ]; then
            draw_ui
            status_ui_dirty=false
            prev_sel=$current_selection
            prev_sect=$CURRENT_SECTION
            prev_state="$current_state"
        fi

        if [ $result -eq 1 ]; then
            # Enter pressed - process selections
            log "User pressed Enter - processing selections"
            if [[ "$mode" == --select-only ]]; then
                save_selection || exit "$?"
            else
                ensure_selected_dependencies
                process_selections || return "$?"
            fi
            break
        elif [ $result -eq 2 ]; then
            # Quit pressed
            log "User pressed Quit - exiting"
            echo -e "${SHOW_CURSOR}"
            clear
            echo -e "${YELLOW}Setup cancelled.${NC}"
            log "=== Setup script cancelled ==="
            exit 130
        fi
    done

    stop_status_loader
    echo -e "${SHOW_CURSOR}"
    log "=== Setup script completed ==="
}

# Cleanup on exit
trap 'echo -e "${SHOW_CURSOR}"; exit 130' INT
trap 'echo -e "${SHOW_CURSOR}"; exit 143' TERM

# Run if executed directly
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    main "$@"
fi
