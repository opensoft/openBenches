#!/usr/bin/env bash

# Host prerequisites only. No credentials are read or stored by this helper.
workbenches_is_wsl() {
    [[ -n "${WSL_DISTRO_NAME:-}" ]] || [[ "$(uname -r)" == *[Mm]icrosoft* ]]
}

workbenches_docker_info() {
    local kind
    if kind="$(workbenches_bounded 8 docker info --format '{{.OSType}}' 2>/dev/null)"; then
        [[ "$kind" == linux ]]
    else
        # The bounded probe also sends TERM on timeout. A timed-out CLI is
        # unavailable, not a request to cancel the installer.
        case "$?" in 130) return 130 ;; *) return 1 ;; esac
    fi
}

workbenches_docker_os() {
    if [[ -f /etc/os-release ]]; then
        (. /etc/os-release; printf '%s\n' "${ID:-unknown}")
    else
        uname -s
    fi
}

workbenches_ubuntu_wsl() {
    workbenches_is_wsl && [[ "$(workbenches_docker_os)" == ubuntu ]]
}

workbenches_local_docker_service() {
    case "$1" in unix:///var/run/docker.sock|unix:///run/docker.sock) ;; *) return 1 ;; esac
    case "$(readlink -f -- "${1#unix://}" 2>/dev/null)" in /run/docker.sock|/var/run/docker.sock|'') ;; *) return 1 ;; esac
    command -v systemctl >/dev/null 2>&1 &&
        [[ "$(systemctl show -p LoadState --value docker.service 2>/dev/null)" == loaded ]]
}

workbenches_docker_socket_exists() {
    [[ -e "$1" || -L "$1" ]]
}

workbenches_docker_socket_denied() {
    [[ -S "$1" && ! -w "$1" ]]
}

workbenches_missing_wsl_engine() {
    local cli
    workbenches_ubuntu_wsl || return 1
    [[ -z "${DOCKER_HOST:-}" && "${DOCKER_CONTEXT:-default}" == default ]] || return 1
    if workbenches_docker_socket_exists /var/run/docker.sock; then return 1; fi
    if workbenches_local_docker_service unix:///var/run/docker.sock; then return 1; fi
    if command -v docker >/dev/null 2>&1; then
        cli="$(type -P docker)" || return 1
        case "$(readlink -f -- "$cli")" in
            */Docker/Docker/resources/bin/docker|/mnt/wsl/docker-desktop/*) ;;
            *) return 1 ;;
        esac
    fi
    # A saved non-default (or unknown) context is not permission to install.
    [[ ! -e "${DOCKER_CONFIG:-$HOME/.docker}/config.json" ]] ||
        [[ "$(workbenches_bounded 8 docker context show 2>/dev/null)" == default ]]
}

workbenches_install_wsl_docker() {
    if [[ "$(workbenches_wsl_state)" != up || "$(ps -p 1 -o comm=)" != systemd ]]; then
        echo 'Native Docker installation requires Ubuntu on WSL 2 with systemd running.'
        return 1
    fi
    printf 'Installing native Docker in %s using Ubuntu packages.\n' "${WSL_DISTRO_NAME:-this Ubuntu distro}"
    sudo apt-get update &&
        sudo apt-get install -y --no-remove docker.io docker-compose-v2 docker-buildx &&
        sudo systemctl start docker.service || return "$?"
    # Bash may have cached the Windows launcher earlier in this setup run.
    hash -r
}

workbenches_install_docker() {
    if workbenches_is_wsl; then
        if workbenches_ubuntu_wsl; then
            local choice
            if ! workbenches_missing_wsl_engine; then
                echo 'A Docker engine or custom context is already configured. No installation was attempted.'
                return 1
            fi
            echo '  1. Install native Docker in this Ubuntu distro (recommended)'
            echo '  2. Use Docker Desktop for Windows'
            if ! read -r -p 'Docker engine [1/2, Enter for 1, Q to cancel]: ' choice; then return 130; fi
            case "$choice" in
                ''|1) workbenches_install_wsl_docker; return "$?" ;;
                2) ;;
                q|Q) return 130 ;;
                *) echo 'Choose 1 or 2 to continue.'; return 1 ;;
            esac
        fi
        echo 'Use Docker Desktop with its WSL 2 backend and Linux containers.'
        echo 'After installation: start Docker Desktop, then enable this distribution in Settings > Resources > WSL Integration.'
        if command -v powershell.exe >/dev/null 2>&1; then
            powershell.exe -NoProfile -Command 'if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Write-Host "Install Docker Desktop from https://docs.docker.com/desktop/setup/install/windows-install/"; exit 1 }; winget install --exact --id Docker.DockerDesktop --accept-source-agreements --accept-package-agreements; exit $LASTEXITCODE' || return "$?"
        else
            echo 'Install Docker Desktop for Windows, then press R to recheck:'
            echo '  https://docs.docker.com/desktop/setup/install/windows-install/'
            return 1
        fi
        return 0
    fi
    case "$(workbenches_docker_os)" in
        ubuntu|debian|pop)
            echo "Installing Docker with sudo apt."
            sudo apt update && sudo apt install -y docker.io
            ;;
        fedora|rhel|centos)
            echo "Installing Docker with sudo dnf."
            sudo dnf install -y docker
            ;;
        alpine)
            echo "Installing Docker with sudo apk."
            sudo apk add docker
            ;;
        arch|endeavouros|manjaro|omarchy)
            echo "Installing Docker, Compose and Buildx with sudo pacman."
            sudo pacman -S --needed docker docker-compose docker-buildx
            ;;
        Darwin|darwin|macos)
            echo "Install Docker Desktop for macOS, then rerun ./setup.sh:"
            echo "  https://www.docker.com/products/docker-desktop/"
            return 1
            ;;
        *)
            echo "Install Docker for your OS, then rerun ./setup.sh:"
            echo "  https://docs.docker.com/get-docker/"
            return 1
            ;;
    esac
}

ensure_docker() {
    local choice status endpoint selected_action="${1:-}"
    if command -v docker >/dev/null 2>&1 && workbenches_docker_info; then
        echo "Docker is available and its daemon is accessible."
        return 0
    else
        status=$?
        case "$status" in 130|143) return "$status" ;; esac
    fi
    if ! command -v docker >/dev/null 2>&1 || workbenches_missing_wsl_engine; then
        echo "Docker is not installed. It is required for workBenches images and container credential recovery."
        if [[ ! -t 0 ]]; then
            echo "Install Docker in an interactive terminal, then rerun ./setup.sh."
            return 1
        fi
        if [[ "$selected_action" != --install ]]; then
            if ! read -r -p "Attempt to install Docker now? [y/N] (Q to cancel): " choice; then
                return 130
            fi
            case "$choice" in
                y|Y|yes|YES|Yes) ;;
                *) echo "Docker installation declined; setup stopped."; return 130 ;;
            esac
        fi
        # Leave local password entry to sudo; never capture it in setup.
        if workbenches_install_docker; then
            :
        else
            status=$?
            echo "Docker installation did not complete; setup stopped."
            return "$status"
        fi
        if ! command -v docker >/dev/null 2>&1; then
            echo "Docker is still unavailable. Install it, then rerun ./setup.sh."
            return 1
        fi
    fi

    if workbenches_docker_info; then
        echo "Docker is available and its daemon is accessible."
        return 0
    else
        status=$?
        case "$status" in 130|143) return "$status" ;; esac
    fi

    # Offer to start only the selected, local system daemon. A remote or
    # rootless Docker context must not cause changes to the system daemon.
    endpoint="$(workbenches_selected_docker_endpoint)" || endpoint=''
    if workbenches_local_docker_service "$endpoint" &&
       ! systemctl is-active --quiet docker.service && [[ -t 0 ]]; then
        if [[ "$selected_action" == --start ]]; then
            choice=y
        elif ! read -r -p "Start the local Docker service now? [y/N] (Q to cancel): " choice; then
            return 130
        fi
        case "$choice" in
            y|Y|yes|YES|Yes)
                if sudo systemctl start docker.service; then
                    if workbenches_docker_info; then
                        echo "Docker is available and its daemon is accessible."
                        return 0
                    else
                        status=$?
                        case "$status" in 130|143) return "$status" ;; esac
                    fi
                else
                    status=$?
                    echo "Starting Docker did not complete; setup stopped."
                    return "$status"
                fi
                ;;
            *) echo "Starting Docker declined; setup stopped."; return 130 ;;
        esac
    fi

    echo "Docker is installed but its daemon is not accessible to this user. Setup stopped."
    if workbenches_ubuntu_wsl && workbenches_local_docker_service "$endpoint"; then
        local socket="${endpoint#unix://}" user
        if workbenches_docker_socket_denied "$socket" && [[ "$(stat -c %G "$socket" 2>/dev/null)" == docker ]]; then
            user="$(id -un)"
            if ! id -nG "$user" | tr ' ' '\n' | grep -qx docker; then
                [[ -t 0 ]] || return 1
                echo 'The docker group grants root-level privileges in this distro.'
                if ! read -r -p 'Add your user to the docker group? [y/N] (Q to cancel): ' choice; then return 130; fi
                case "$choice" in
                    y|Y|yes|YES|Yes) sudo usermod -aG docker "$user" || return "$?" ;;
                    q|Q) return 130 ;;
                    *) return 1 ;;
                esac
            fi
            echo 'Exit this terminal, open a new shell in this Ubuntu distro, and rerun ./setup.sh.'
            return 75
        fi
    elif workbenches_is_wsl; then
        echo 'Start Docker Desktop, select Linux containers, and enable this distribution under Settings > Resources > WSL Integration.'
    elif [[ "$endpoint" == unix:///var/run/docker.sock || "$endpoint" == unix:///run/docker.sock ]] && [[ -t 0 ]] &&
         command -v usermod >/dev/null 2>&1 && getent group docker >/dev/null 2>&1 &&
         ! id -nG | tr ' ' '\n' | grep -qx docker; then
        echo 'The docker group grants administrator-equivalent access to this machine.'
        if ! read -r -p 'Add your user to the docker group? [y/N] (Q to cancel): ' choice; then return 130; fi
        case "$choice" in
            y|Y|yes|YES|Yes)
                sudo usermod -aG docker "$(id -un)" || return "$?"
                echo 'Sign out and back in to activate group access, then rerun ./setup.sh.'
                return 1 ;;
            q|Q) return 130 ;;
        esac
    fi
    echo "Check your Docker context, daemon and local Docker access permissions."
    echo "  https://docs.docker.com/engine/install/linux-postinstall/"
    return 1
}
