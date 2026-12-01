#!/usr/bin/env bash
# Dedicated server for the optional Windows Docker transport. Invoked by WSL
# as root only after explicit opt-in; no edits to an existing SSH service.
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# == 4 ]] || fail 'Expected a WSL distro, Linux login, port and client public key.'
distro=$1 login=$2 port=$3 client_key=$4
# Ubuntu sudo normally clears WSL_DISTRO_NAME. The explicit argument labels
# this request; every operation still runs inside the current Linux instance.
[[ "$distro" =~ ^[A-Za-z0-9][A-Za-z0-9.-]{0,47}$ &&
   "${WSL_DISTRO_NAME:-$distro}" == "$distro" &&
   "$(uname -r)" == *[Mm]icrosoft* && "$(id -u)" == 0 ]] ||
    fail 'Run this helper only in the selected WSL distro.'
[[ "$(ps -p 1 -o comm=)" == systemd ]] || fail 'This transport requires systemd in Ubuntu WSL.'
[[ "$login" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$(id -u "$login")" != 0 ]] || fail 'A non-root Linux login is required.'
[[ "$port" =~ ^[1-9][0-9]{3,4}$ && "$port" -ge 1024 && "$port" -le 65535 ]] || fail 'Choose a port from 1024 to 65535.'
[[ "$client_key" =~ ^ssh-ed25519[[:space:]][A-Za-z0-9+/]{68}$ ]] || fail 'Expected one Ed25519 public key.'
[[ -x /usr/bin/docker && -S /var/run/docker.sock ]] || fail 'Install and start native Docker in this distro first.'
[[ "$(runuser -u "$login" -- /usr/bin/docker --host=unix:///var/run/docker.sock version --format '{{.Server.Os}}')" == linux ]] ||
    fail 'The selected Linux login cannot use the native Docker socket.'

state=/etc/openbenches-docker-ssh
service=openbenches-docker-ssh.service
unit="/etc/systemd/system/$service"
claim="$(printf '%s\n' "$login" "$port" "$client_key")"

if [[ -e "$state" || -L "$state" || -e "$unit" || -L "$unit" ]]; then
    [[ ! -L "$state" && -r "$state/managed" && -f "$unit" && ! -L "$unit" &&
       "$(cat "$state/managed")" == "$claim" ]] ||
        fail 'Existing Docker SSH configuration differs. No listener, configuration, or key was replaced.'
    if ! systemctl is-active --quiet "$service"; then
        [[ -z "$(ss -H -ltn "sport = :$port")" ]] || fail "Port $port is already in use."
        systemctl start "$service"
    fi
else
    [[ -z "$(ss -H -ltn "sport = :$port")" ]] || fail "Port $port is already in use."
    if [[ ! -x /usr/sbin/sshd ]]; then
        . /etc/os-release
        [[ "${ID:-}" == ubuntu ]] || fail 'Automatic OpenSSH installation supports Ubuntu only.'
        for existing in ssh.service ssh.socket sshd.service; do
            [[ "$(systemctl show -p LoadState --value "$existing")" == not-found ]] ||
                fail "Existing $existing configuration was found. Install OpenSSH separately to preserve it."
        done
        # Prevent the package from starting its general-purpose network
        # listeners during installation. They were absent before this action.
        systemctl mask --runtime ssh.service ssh.socket sshd.service
        restore_package_units() {
            systemctl disable ssh.socket ssh.service >/dev/null 2>&1 || :
            systemctl unmask --runtime ssh.service ssh.socket sshd.service >/dev/null
        }
        trap restore_package_units EXIT
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove openssh-server
        restore_package_units
        trap - EXIT
    fi
    mkdir -m 0755 -- "$state"
    ssh-keygen -q -t ed25519 -N '' -f "$state/host_key"
    printf 'restrict %s\n' "$client_key" > "$state/authorized_keys"
    chmod 0644 "$state/authorized_keys"
    printf '%s\n' \
        '#!/usr/bin/env bash' \
        '[[ "${SSH_ORIGINAL_COMMAND:-}" == "docker system dial-stdio" ]] || exit 126' \
        'exec /usr/bin/docker --host=unix:///var/run/docker.sock system dial-stdio' > "$state/docker-stdio"
    chmod 0755 "$state/docker-stdio"
    printf '%s\n' \
        "Port $port" 'ListenAddress 127.0.0.1' "HostKey $state/host_key" \
        "AuthorizedKeysFile $state/authorized_keys" "AllowUsers $login" \
        'AuthenticationMethods publickey' 'PermitRootLogin no' \
        'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'UsePAM yes' \
        'DisableForwarding yes' 'PermitTTY no' 'PermitUserRC no' 'PrintMotd no' \
        'PidFile /run/openbenches-docker-sshd.pid' "ForceCommand $state/docker-stdio" \
        > "$state/sshd_config"
    install -d -m 0755 /run/sshd
    /usr/sbin/sshd -t -f "$state/sshd_config"
    (
        set -o noclobber
        printf '%s\n' '[Unit]' 'Description=OpenBenches Windows Docker SSH (loopback only)' \
            'After=docker.service' '[Service]' 'Type=simple' \
            'ExecStartPre=/usr/bin/mkdir -p /run/sshd' \
            "ExecStart=/usr/sbin/sshd -D -e -f $state/sshd_config" \
            '[Install]' 'WantedBy=multi-user.target' > "$unit"
    )
    printf '%s\n' "$claim" > "$state/managed"
    systemctl daemon-reload
    systemctl enable --now "$service"
fi
for attempt in {1..25}; do
    if systemctl is-active --quiet "$service" &&
       [[ "$(ss -H -ltn "sport = :$port" | awk '{print $4}')" == "127.0.0.1:$port" ]]; then
        awk '{print "OPENBENCHES_HOST_KEY=" $1 " " $2}' "$state/host_key.pub"
        exit 0
    fi
    sleep 0.2
done
fail 'The expected loopback-only Docker SSH listener was not found.'
