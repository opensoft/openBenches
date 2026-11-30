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
windows_script="$(wslpath -w "$root/setup-wsl-docker-ssh.ps1")"
args=(-Distro "$WSL_DISTRO_NAME" -LinuxUser "$(id -un)" -Port "$port")
if $check; then
    args+=(-Check)
else
    printf 'Set up a dedicated Windows SSH connection to native Docker in %s on loopback port %s.\n' \
        "$WSL_DISTRO_NAME" "$port"
    echo 'This may install OpenSSH in this distro. The dedicated key grants Docker control within it.'
    if ! read -r -p 'Enable this optional transport? [y/N] ' answer; then exit 130; fi
    case "$answer" in y|Y|yes|Yes|YES) ;; *) exit 130 ;; esac
    args+=(-Enable -LinuxHelper "$root/lib/wsl-docker-ssh-host.sh")
fi
exec powershell.exe -NoProfile -NonInteractive -File "$windows_script" "${args[@]}" </dev/null
