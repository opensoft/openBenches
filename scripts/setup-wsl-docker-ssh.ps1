# Optional Windows client setup; requires an explicit -Enable or -Check.
[CmdletBinding(DefaultParameterSetName = 'Check')]
param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.-]{0,47}$')][string]$Distro,
    [Parameter(Mandatory)][ValidatePattern('^[a-z_][a-z0-9_-]{0,31}$')][string]$LinuxUser,
    [ValidateRange(1024, 65535)][int]$Port = 22461,
    [Parameter(Mandatory, ParameterSetName = 'Enable')][switch]$Enable,
    [Parameter(Mandatory, ParameterSetName = 'Enable')][ValidatePattern('^/[^\r\n]+/scripts/lib/wsl-docker-ssh-host\.sh$')][string]$LinuxHelper,
    [Parameter(Mandatory, ParameterSetName = 'Check')][switch]$Check
)
$ErrorActionPreference = 'Stop'
$wsl = (Get-Command wsl.exe -CommandType Application).Source
$ssh = (Get-Command ssh.exe -CommandType Application).Source
$keygen = (Get-Command ssh-keygen.exe -CommandType Application).Source
$docker = (Get-Command docker.exe -CommandType Application).Source
$context = 'wb-wsl-' + $Distro.ToLowerInvariant()
$endpoint = "ssh://$context"
$keyPattern = '^ssh-ed25519 [A-Za-z0-9+/]{68}$'
$utf8 = [Text.UTF8Encoding]::new($false)

function Invoke-SelectedWsl([string[]]$Arguments) {
    $lines = & $wsl --distribution $Distro @Arguments
    if ($LASTEXITCODE -ne 0) { throw "WSL Docker SSH setup failed in $Distro (exit $LASTEXITCODE)." }
    $lines | ForEach-Object { $_.Replace([string][char]0, '').TrimEnd() }
}

function Assert-PlainPath([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Not modifying linked SSH path: $Path"
    }
}

$sshDir = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.ssh'
$managedDir = Join-Path $sshDir 'openbenches-wsl'
$profile = Join-Path $managedDir $context
$identity = Join-Path $profile 'id_ed25519'
$hostKeys = Join-Path $profile 'known_hosts'
$config = Join-Path $sshDir 'config'
@($sshDir, $managedDir, $profile, $identity, "$identity.pub", $hostKeys, $config) |
    ForEach-Object { Assert-PlainPath $_ }
$marker = "# BEGIN OpenBenches Docker SSH $context"
$block = @"
$marker
Host $context
    HostName 127.0.0.1
    Port $Port
    User $LinuxUser
    HostKeyAlias $context
    IdentityFile "$($identity.Replace('\','/'))"
    UserKnownHostsFile "$($hostKeys.Replace('\','/'))"
    GlobalKnownHostsFile none
    IdentitiesOnly yes
    IdentityAgent none
    StrictHostKeyChecking yes
    BatchMode yes
    ConnectTimeout 5
# END OpenBenches Docker SSH $context
"@
$configText = if ([IO.File]::Exists($config)) { [IO.File]::ReadAllText($config) } else { '' }
$managed = $configText.Contains($marker)
if ($managed -and !$configText.Replace("`r`n", "`n").Contains($block.Replace("`r`n", "`n"))) {
    throw 'Existing OpenBenches SSH settings differ. Nothing was overwritten.'
}
$names = @(& $docker context ls --format '{{.Name}}')
if ($LASTEXITCODE -ne 0) { throw 'Cannot read Windows Docker contexts.' }
$hasContext = $names -contains $context
if ($hasContext) {
    $configuredEndpoint = & $docker context inspect $context --format '{{.Endpoints.docker.Host}}'
    if (!$managed -or $LASTEXITCODE -ne 0 -or $configuredEndpoint -cne $endpoint) {
        throw "Docker context $context already exists and was not changed."
    }
}

if ($Enable) {
    $effective = @(& $ssh -G $context 2>$null)
    if ($LASTEXITCODE -ne 0) { throw 'Windows OpenSSH could not parse the existing client configuration.' }
    if (!$managed -and (
            $configText -match "(?im)^\s*Host\s+[^\r\n]*\b$([regex]::Escape($context))(?=\s|$)" -or
            !($effective -ccontains "hostname $context"))) {
        throw "SSH alias $context is already configured. It was not changed."
    }
    if (!$managed -and (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)) {
        throw "TCP port $Port is already in use on Windows. Choose a different port."
    }
    $server = Invoke-SelectedWsl @('--user', $LinuxUser, '--exec', '/usr/bin/docker',
        '--host=unix:///var/run/docker.sock', 'version', '--format', '{{.Server.Os}}')
    if ($server -cne 'linux') { throw 'The selected WSL user needs access to its native Linux Docker engine.' }

    if (!(Test-Path -LiteralPath $profile)) {
        New-Item -ItemType Directory -Path $profile -Force | Out-Null
    }
    if (!$managed -and !([IO.File]::Exists($identity) -or [IO.File]::Exists("$identity.pub"))) {
        $emptyPassphrase = if ($PSVersionTable.PSVersion.Major -lt 7) { '""' } else { '' }
        & $keygen -q -t ed25519 -N $emptyPassphrase -f $identity
        if ($LASTEXITCODE -ne 0) { throw 'Dedicated key generation failed.' }
    }
    if (!([IO.File]::Exists($identity) -and [IO.File]::Exists("$identity.pub"))) {
        throw 'Incomplete dedicated keypair; no key was replaced.'
    }
    $key = (([IO.File]::ReadAllText("$identity.pub").Trim() -split '\s+')[0..1]) -join ' '
    if ($key -cnotmatch $keyPattern) { throw 'Invalid dedicated Ed25519 public key.' }

    Write-Host "Configuring the separate loopback-only SSH service inside $Distro..."
    $provisioned = @(Invoke-SelectedWsl @('--user', 'root', '--exec', '/bin/bash',
        $LinuxHelper, $LinuxUser, "$Port", $key))
    $pins = @($provisioned | Where-Object { $_ -clike 'OPENBENCHES_HOST_KEY=*' })
    if ($pins.Count -ne 1) { throw 'The selected distro did not return one host key.' }
    $hostKey = $pins[0].Substring('OPENBENCHES_HOST_KEY='.Length)
    if ($hostKey -cnotmatch $keyPattern) { throw 'Invalid host key from the selected distro.' }
    $pin = "$context $hostKey"
    if ([IO.File]::Exists($hostKeys)) {
        if ([IO.File]::ReadAllText($hostKeys).Trim() -cne $pin) {
            throw 'The pinned host key differs. It was not replaced.'
        }
    } else {
        if ($managed) { throw 'The existing SSH alias has lost its host-key pin. It was not re-trusted.' }
        [IO.File]::WriteAllText($hostKeys, "$pin`n", $utf8)
    }
    if (!$managed) {
        # Append one scoped stanza, leaving all original bytes untouched.
        [IO.File]::AppendAllText($config, "`n$block`n", $utf8)
    }
} elseif (!$hasContext) {
    throw "Context $context is not configured. Opt in from the selected WSL distro first."
}

$effective = @(& $ssh -G $context 2>$null)
if ($LASTEXITCODE -ne 0) { throw 'Cannot resolve the Windows SSH alias.' }
foreach ($setting in @('hostname 127.0.0.1', "port $Port", "user $LinuxUser", "hostkeyalias $context",
                      'identitiesonly yes', 'identityagent none', 'stricthostkeychecking true',
                      "userknownhostsfile $($hostKeys.Replace('\','/'))",
                      "identityfile $($identity.Replace('\','/'))")) {
    if (!($effective -contains $setting)) { throw "Existing SSH defaults conflict with the dedicated alias ($setting)." }
}
if ((@($effective | Where-Object { $_ -like 'identityfile *' })).Count -ne 1) {
    throw 'The SSH alias resolves to more than the dedicated identity. No context was created.'
}
if (!$hasContext) {
    & $docker --host $endpoint version --format '{{.Server.Os}} {{.Server.Version}}'
    if ($LASTEXITCODE -ne 0) { throw 'The pinned Windows-to-WSL SSH connection failed. No Docker context was created.' }
    & $docker context create $context --description "OpenBenches native Docker in $Distro (local SSH)" --docker "host=$endpoint"
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the dedicated Docker context.' }
}
& $docker --context $context version --format '{{.Server.Os}} {{.Server.Version}}'
if ($LASTEXITCODE -ne 0) { throw "Docker over SSH is not reachable via $context." }
Write-Host "Ready: docker --context $context ps"
