#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
check=false
if [[ "${1:-}" == --check ]]; then check=true; shift; fi
port="${1:-22461}"
if [[ $# -gt 1 || ! "$port" =~ ^[1-9][0-9]{3,4}$ || "$port" -lt 1024 || "$port" -gt 65535 ]]; then
    echo 'Usage: ./setup.sh --docker-ssh [--check] [port (1024–65535)]' >&2
    exit 2
fi
if [[ -z "${WSL_DISTRO_NAME:-}" || ! -x /usr/bin/docker ]] ||
   ! command -v powershell.exe >/dev/null || ! command -v wslpath >/dev/null; then
    echo 'Run inside the selected Ubuntu WSL distro with native Docker and Windows interoperability.' >&2
    exit 1
fi

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$WSL_DISTRO_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9.-]{0,47}$ ]] || fail 'Use a WSL distro name containing only letters, digits, dots and hyphens.'
for client in ssh.exe ssh-keygen.exe docker.exe; do
    command -v "$client" >/dev/null || fail "Windows $client is required and must be on PATH."
done
login="$(id -un)"
[[ "$login" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$(id -u)" != 0 ]] || fail 'Run setup as the ordinary Linux user, not root.'
context="wb-wsl-${WSL_DISTRO_NAME,,}"
endpoint="ssh://$context"
win_home="$(powershell.exe -NoProfile -NonInteractive -Command '[Environment]::GetFolderPath("UserProfile")' </dev/null | tr -d '\000\r')"
ssh_dir="$(wslpath -u "$win_home")/.ssh"
config="$ssh_dir/config"
managed_dir="$ssh_dir/openbenches-wsl"
profile="$managed_dir/$context"
identity="$profile/id_ed25519"
known_hosts="$profile/known_hosts"
for path in "$ssh_dir" "$managed_dir" "$profile" "$identity" "$identity.pub" "$known_hosts" "$config"; do
    [[ ! -L "$path" ]] || fail "Not modifying linked SSH path: $path"
done
identity_win="$(wslpath -m "$identity")"
known_hosts_win="$(wslpath -m "$known_hosts")"
marker="# BEGIN OpenBenches Docker SSH $context"
managed=false
if [[ -f "$config" ]] && tr -d '\r' < "$config" | grep -Fxq -- "$marker"; then managed=true; fi
configs="$(docker.exe context ls --format '{{.Name}}' </dev/null | tr -d '\r')"
has_context=false
if grep -Fxq -- "$context" <<< "$configs"; then
    has_context=true
    [[ "$managed" == true && "$(docker.exe context inspect "$context" --format '{{.Endpoints.docker.Host}}' </dev/null | tr -d '\r')" == "$endpoint" ]] ||
        fail "Docker context $context already exists and was not changed."
fi

ssh_effective() { ssh.exe -G "$context" </dev/null 2>/dev/null | tr -d '\r'; }
verify_alias() {
    local settings entry
    settings="$(ssh_effective)" || fail 'Cannot resolve the Windows SSH alias.'
    for entry in 'hostname 127.0.0.1' "port $port" "user $login" "hostkeyalias $context" \
        'identitiesonly yes' 'identityagent none' 'stricthostkeychecking true' 'globalknownhostsfile none' \
        "userknownhostsfile $known_hosts_win" "identityfile $identity_win"; do
        grep -Fxq -- "$entry" <<< "$settings" || fail "Existing SSH settings conflict with $context ($entry)."
    done
    [[ "$(grep -c '^identityfile ' <<< "$settings")" == 1 ]] ||
        fail 'The SSH alias selects more than its dedicated identity.'
    if grep -Ei '^(proxycommand|proxyjump) ' <<< "$settings" | grep -Eiv ' none$' >/dev/null; then
        fail 'The SSH alias would use a proxy instead of a direct loopback connection.'
    fi
}

if $check; then
    $has_context || fail "Context $context is not configured. Opt in from the selected WSL distro first."
else
    if $managed; then
        verify_alias
        [[ -f "$known_hosts" ]] || fail 'The existing alias has lost its host-key pin. It was not re-trusted.'
    else
        old_settings="$(ssh_effective)" || fail 'Windows OpenSSH cannot parse its existing configuration.'
        if grep -Ei '^(proxycommand|proxyjump) ' <<< "$old_settings" | grep -Eiv ' none$' >/dev/null; then
            fail 'Windows SSH defaults select a proxy; the loopback transport was not configured.'
        fi
        if ! grep -Fxq -- "hostname $context" <<< "$old_settings" ||
           { [[ -f "$config" ]] && awk -v name="$context" '
               tolower($1)=="host" { for(i=2; i<=NF; i++) if(tolower($i)==name) found=1 }
               END { exit !found }' "$config"; }; then
            fail "SSH alias $context is already configured. It was not changed."
        fi
        windows_listener="$(powershell.exe -NoProfile -NonInteractive -Command \
            "if (Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue) { 'busy' }" </dev/null | tr -d '\000\r')"
        [[ -z "$windows_listener" && -z "$(ss -H -ltn "sport = :$port")" ]] ||
            fail "TCP port $port is already in use. Choose a different port."
    fi
    [[ "$(/usr/bin/docker --host=unix:///var/run/docker.sock version --format '{{.Server.Os}}')" == linux ]] ||
        fail 'The selected WSL user needs access to its native Linux Docker engine.'
    printf 'Set up Windows SSH access to native Docker in %s on loopback port %s.\n' "$WSL_DISTRO_NAME" "$port"
    echo 'This may install OpenSSH in this distro. The dedicated key grants Docker control within it.'
    if ! read -r -p 'Enable this optional transport? [y/N] ' answer; then exit 130; fi
    case "$answer" in y|Y|yes|Yes|YES) ;; *) exit 130 ;; esac

    mkdir -p -- "$profile"
    if ! $managed && [[ ! -e "$identity" && ! -e "$identity.pub" ]]; then
        ssh-keygen.exe -q -t ed25519 -N '' -f "$identity_win" </dev/null
    fi
    [[ -f "$identity" && -f "$identity.pub" ]] || fail 'Incomplete dedicated keypair; no key was replaced.'
    client_key="$(awk '{print $1 " " $2}' "$identity.pub" | tr -d '\r')"
    key_pattern='^ssh-ed25519 [A-Za-z0-9+/]{68}$'
    [[ "$client_key" =~ $key_pattern ]] || fail 'Invalid dedicated Ed25519 public key.'

    echo "Configuring the separate loopback-only SSH service inside $WSL_DISTRO_NAME..."
    provisioned="$(sudo /bin/bash "$root/lib/wsl-docker-ssh-host.sh" "$WSL_DISTRO_NAME" "$login" "$port" "$client_key")" ||
        fail 'The scoped WSL SSH service could not be configured.'
    host_key="$(sed -n 's/^OPENBENCHES_HOST_KEY=//p' <<< "$provisioned")"
    [[ "$host_key" =~ $key_pattern ]] || fail 'The selected distro did not return one valid host key.'
    pin="$context $host_key"
    if [[ -f "$known_hosts" ]]; then
        [[ "$(tr -d '\r' < "$known_hosts")" == "$pin" ]] || fail 'The pinned host key differs. It was not replaced.'
    else
        (set -o noclobber; printf '%s\n' "$pin" > "$known_hosts")
    fi
    if ! $managed; then
        # Append one scoped stanza and leave all existing bytes intact.
        printf '%s\n' '' "$marker" \
            "Host $context" '    HostName 127.0.0.1' "    Port $port" "    User $login" \
            "    HostKeyAlias $context" "    IdentityFile \"$identity_win\"" \
            "    UserKnownHostsFile \"$known_hosts_win\"" '    GlobalKnownHostsFile none' \
            '    IdentitiesOnly yes' '    IdentityAgent none' '    StrictHostKeyChecking yes' \
            '    BatchMode yes' '    ConnectTimeout 5' "# END OpenBenches Docker SSH $context" >> "$config"
    fi
fi

verify_alias
if ! $has_context; then
    docker.exe --host "$endpoint" version --format '{{.Server.Os}} {{.Server.Version}}' </dev/null ||
        fail 'The pinned Windows-to-WSL SSH connection failed. No Docker context was created.'
    docker.exe context create "$context" --description "OpenBenches native Docker in $WSL_DISTRO_NAME (local SSH)" \
        --docker "host=$endpoint" </dev/null
fi
docker.exe --context "$context" version --format '{{.Server.Os}} {{.Server.Version}}' </dev/null
printf 'Ready: docker --context %s ps\n' "$context"
