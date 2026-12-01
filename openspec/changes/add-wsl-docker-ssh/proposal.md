# Opt-in Windows Docker SSH transport

Native Docker in WSL needs no SSH for local setup. Provide an optional,
same-host Windows Docker context for people who want Windows tools to use the
engine in their selected WSL distro. Do not enable SSH for normal installs.

Use a separate loopback listener, dedicated key and host-key pin, and a
Docker-only forced command. Preserve existing keys, services, and Docker
contexts; never switch the default context. Qualify on the disposable distro.
Implementation and acceptance: `specs/255-wsl-docker-ssh/`.
