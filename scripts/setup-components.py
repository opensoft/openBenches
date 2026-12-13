#!/usr/bin/env python3
"""Inspect installation artifacts and remove explicitly selected components."""
import argparse
import getpass
import functools
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

from setup_prompts import cancellation_signals

try:
    import workbenches_host as host
except ImportError:
    if os.environ.get('WORKBENCHES_HOST_RPC'):
        raise
    host = None


def native_which(name):
    return host.which(name) if host else shutil.which(name)


def native_resolve(path):
    return host.resolve(path) if host else path.resolve()


def native_read_text(path):
    return host.read_text(path) if host else path.read_text()


def native_access(path, mode):
    return host.access(path, mode) if host else os.access(path, mode)

ROOT = Path(__file__).resolve().parents[1]
COMMANDS = {
    'claude_cli': ('claude',), 'copilot_cli': ('copilot',), 'codex_cli': ('codex',),
    'antigravity_cli': ('agy',), 'opencode_cli': ('opencode',), 'pi_cli': ('pi',),
    'spec_kit': ('specify',), 'openspec': ('openspec',), 'vscode': ('code',),
    'warp': ('warp-terminal',), 'wave': ('wave', 'waveterm', 'wave-terminal'),
    'amnezia_vpn': ('AmneziaVPN', 'amnezia-vpn'), '0dcloud_vpn': ('0dcloud',),
}
NPM = {'claude_cli': '@anthropic-ai/claude-code', 'copilot_cli': '@github/copilot',
       'codex_cli': '@openai/codex', 'opencode_cli': 'opencode-ai',
       'pi_cli': '@earendil-works/pi-coding-agent', 'openspec': '@fission-ai/openspec'}
PACKAGES = {
    'claude_cli': ('claude-code', 'claude-code-bin'),
    'copilot_cli': ('github-copilot-cli', 'github-copilot-cli-bin'),
    'codex_cli': ('codex', 'codex-bin'), 'antigravity_cli': ('antigravity',),
    'opencode_cli': ('opencode', 'opencode-bin'), 'pi_cli': ('pi-coding-agent',),
    'spec_kit': ('specify-cli',), 'openspec': ('openspec',),
    'vscode': ('code', 'visual-studio-code-bin', 'visual-studio-code'),
    'warp': ('warp-terminal', 'warp-terminal-bin'),
    'wave': ('waveterm', 'waveterm-bin', 'wave-terminal'),
    'amnezia_vpn': ('amnezia-vpn', 'amneziavpn'), '0dcloud_vpn': ('0dcloud',),
}
FLATPAKS = {'vscode': 'com.visualstudio.code', 'warp': 'dev.warp.Warp',
            'wave': 'dev.waveterm.waveterm', 'amnezia_vpn': 'org.amnezia.AmneziaVPN'}


def read_command(argv, env=None, timeout=15):
    if host and host.active() and Path(argv[0]).name != 'docker':
        return host.run(argv, capture_output=True, text=True, timeout=timeout, env=env)
    return subprocess.run(argv, capture_output=True, text=True, timeout=timeout, env=env)


def apply_command(argv, env=None):
    if host and host.active() and Path(argv[0]).name != 'docker':
        # Enter in the TUI already approves these exact removals. Native
        # package commands run without a second package-manager confirmation;
        # sudo authentication, when needed, stays in the host launcher.
        argv = list(argv)
        if 'apt-get' in argv or 'dnf' in argv:
            argv.insert(argv.index('apt-get' if 'apt-get' in argv else 'dnf') + 1, '-y')
        elif 'pacman' in argv:
            argv.insert(argv.index('pacman') + 1, '--noconfirm')
        elif 'flatpak' in argv:
            argv.insert(argv.index('flatpak') + 1, '-y')
        result = host.run(argv, env=env, timeout=300)
    else:
        result = subprocess.run(argv, env=env)
    if result.returncode in (130, -2, 143, -15):
        raise SystemExit(130 if result.returncode in (130, -2) else 143)
    if result.returncode:
        raise ValueError('Removal command failed; retry after resolving its error')


def executable_paths(component):
    home = Path.home()
    result = []
    for command in COMMANDS[component]:
        located = native_which(command)
        if located:
            result.append(Path(located).absolute())
        for prefix in (home / '.local/bin', home / '.npm-global/bin',
                       home / '.opencode/bin', home / '.antigravity/bin'):
            path = prefix / command
            if path.is_file() and native_access(path, os.X_OK):
                result.append(path.absolute())
    return list(dict.fromkeys(result))


def snap_packages():
    """Read Snap once per inventory; WSL may have its client without snapd."""
    if not native_which('snap'):
        return set()
    try:
        result = read_command(['snap', 'list'], timeout=2)
    except (OSError, subprocess.TimeoutExpired):
        return set()
    if result.returncode:
        return set()
    return {line.split()[0] for line in result.stdout.splitlines()[1:] if line.split()}


def package_installation(component, executable=None):
    """Only known package IDs are eligible; never remove a shared dependency."""
    allowed = PACKAGES[component]
    if native_which('pacman'):
        for name in allowed:
            if read_command(['pacman', '-Q', name]).returncode == 0:
                return ['pacman', '-R', '--', name]
    if native_which('dpkg-query') and native_which('apt-get'):
        for name in allowed:
            row = read_command(['dpkg-query', '-W', '-f=${Status}', name])
            if row.returncode == 0 and row.stdout.strip() == 'install ok installed':
                return ['apt-get', 'remove', '--no-auto-remove', '--', name]
    if native_which('rpm') and native_which('dnf'):
        for name in allowed:
            if read_command(['rpm', '-q', name]).returncode == 0:
                return ['dnf', '--setopt=clean_requirements_on_remove=False', 'remove', name]
    installed_snaps = snap_packages()
    for name in allowed:
        if name in installed_snaps:
            return ['snap', 'remove', name]
    if component in FLATPAKS and native_which('flatpak'):
        name = FLATPAKS[component]
        for scope in ('--user', '--system'):
            if read_command(['flatpak', scope, 'info', name]).returncode == 0:
                return ['flatpak', scope, 'uninstall', name]
    return None


def tool_installed(component):
    return bool(executable_paths(component) or package_installation(component))


def npm_removal(component, path):
    package = NPM.get(component)
    npm = native_which('npm')
    if not package or not npm:
        return None
    prefixes = [path.parent.parent]
    result = read_command([npm, 'prefix', '--global'])
    if result.returncode == 0 and result.stdout.strip():
        prefixes.append(Path(result.stdout.strip()))
    for prefix in dict.fromkeys(prefixes):
        directory = prefix / 'lib/node_modules' / package
        try:
            metadata = json.loads(native_read_text(directory / 'package.json'))
        except (OSError, ValueError):
            continue
        if metadata.get('name') == package and native_resolve(path).is_relative_to(native_resolve(directory)):
            command = [npm, 'uninstall', '--global', '--ignore-scripts', '--prefix', str(prefix), package]
            if not native_access(directory.parent, os.W_OK):
                command.insert(0, 'sudo')
            return command
    return None


def native_removal(component, path):
    home = Path.home()
    if component == 'claude_cli' and path == home / '.local/bin/claude':
        payload = home / '.local/share/claude'
        if payload.is_symlink() or not native_resolve(path).is_relative_to(payload):
            return False
        path.unlink()
        if payload.exists():
            shutil.rmtree(payload)
        return True
    known = {'opencode_cli': home / '.opencode/bin/opencode',
             'antigravity_cli': home / '.antigravity/bin/agy'}
    if known.get(component) == path:
        if not native_resolve(path).is_relative_to(native_resolve(path.parent)):
            raise ValueError('Native launcher points outside its installation directory')
        path.unlink()
        return True
    if path == home / '.local/bin' / COMMANDS[component][0] and not path.is_symlink():
        # Official standalone Unix installers place native executables here.
        # Keep custom shell/Python wrappers whose ownership is unknown.
        with path.open('rb') as stream:
            if stream.read(4) == b'\x7fELF':
                path.unlink()
                return True
    return False


def uninstall_tool(component):
    # Remove all recognized copies, then verify actual absence. A successful
    # package command against an empty/wrong prefix is not an uninstall.
    for _ in range(8):
        paths = executable_paths(component)
        package = package_installation(component)
        if not paths and not package:
            print('Component is uninstalled. Credentials, profiles, and projects were preserved.')
            return
        if package:
            privileged = package[0] != 'flatpak' or '--system' in package
            apply_command(['sudo', *package] if privileged else package)
        elif component == 'spec_kit' and native_which('uv'):
            apply_command(['uv', 'tool', 'uninstall', 'specify-cli'])
        else:
            path = paths[0]
            command = npm_removal(component, path)
            if command:
                apply_command(command)
            elif not native_removal(component, path):
                raise ValueError(f'Unrecognized installation at {path}; remove it with its original installer. No files were deleted from this installation')
        if executable_paths(component) == paths and package_installation(component) == package:
            raise ValueError('Component is still installed after removal; check the installer output')
    raise ValueError('Component is still installed after removal; check for another installation')


def bench_identity(name):
    benches = json.loads((ROOT / 'config/bench-config.json').read_text())['benches']
    # Rust is still supported by the Wave launcher but is outside the setup catalog.
    relative = Path('devBenches/rustBench' if name == 'rustBench' and name not in benches
                    else benches[name]['path'])
    if relative.is_absolute() or '..' in relative.parts or len(relative.parts) != 2 or relative.parts[0] not in ('devBenches', 'sysBenches', 'bioBenches'):
        raise ValueError('Invalid bench checkout path')
    repo = {'dotNetBench': 'dotnet-bench', '365Bench': 'm365-bench'}.get(name)
    if not repo:
        repo = re.sub(r'([a-z0-9])([A-Z])', r'\1-\2', name).lower()
    user = os.environ.get('USER') or getpass.getuser()
    directory = ROOT / relative
    if directory.resolve() != directory.absolute():
        raise ValueError('Bench checkout path contains a symlink; its runtime was preserved')
    return directory, repo, {repo + ':latest', repo + ':' + user}


def local_docker_environment():
    context = os.environ.get('DOCKER_CONTEXT')
    endpoint = os.environ.get('DOCKER_HOST') if not context else None
    if not endpoint:
        command = ['docker', 'context', 'inspect']
        if context:
            command.append(context)
        result = read_command(command + ['--format', '{{.Endpoints.docker.Host}}'])
        if result.returncode:
            raise ValueError('Cannot verify the local Docker context')
        endpoint = result.stdout.strip()
    if not endpoint.startswith('unix://'):
        raise ValueError('Bench management requires a local Docker socket')
    # Keep every operation on the endpoint just verified, even if another
    # terminal changes the default context while setup is running.
    env = dict(os.environ, DOCKER_HOST=endpoint)
    env.pop('DOCKER_CONTEXT', None)
    return env


def docker_inventory(env=None):
    env = env or local_docker_environment()
    result = read_command(['docker', 'image', 'ls', '--format', '{{.Repository}}:{{.Tag}}'], env=env)
    if result.returncode:
        raise ValueError('Docker image inventory is unavailable')
    images = set(result.stdout.splitlines())
    result = read_command(['docker', 'ps', '-aq'], env=env)
    if result.returncode:
        raise ValueError('Docker container inventory is unavailable')
    ids = result.stdout.split()
    containers = []
    if ids:
        result = read_command(['docker', 'inspect', *ids], env=env)
        if result.returncode:
            raise ValueError('Docker container inventory changed; refresh and retry')
        containers = json.loads(result.stdout)
    return images, containers


def bench_resources(name, inventory):
    directory, repo, refs = bench_identity(name)
    images, containers = inventory
    selected = []
    for row in containers:
        image = row.get('Config', {}).get('Image', '')
        container_name = row.get('Name', '').lstrip('/')
        if container_name == repo:
            labels = row.get('Config', {}).get('Labels') or {}
            working = labels.get('com.docker.compose.project.working_dir')
            if image not in refs or (working and not Path(working).resolve().is_relative_to(directory.resolve())):
                raise ValueError(f'{repo} belongs to another installation; it was preserved')
            selected.append(row)
    return images & refs, selected


SNAPSHOT_BENCHES = {'cloudBench': 'cloud-bench', '365Bench': 'm365-bench'}
SNAPSHOT_PREFIX = 'localhost/openbenches-local-state/'
MAX_RECOVERY_BYTES = 4096
MAX_OVERRIDE_BYTES = 65536


def snapshot_candidate(name, rows):
    repo = SNAPSHOT_BENCHES.get(name)
    if repo:
        return next((row for row in rows if row.get('Name') == '/' + repo and
                     row.get('Config', {}).get('Image', '').startswith(SNAPSHOT_PREFIX)), None)
    return None


def migration_data(path, limit):
    # The saved Compose override may be outside the Tools mounts. Read only
    # the bounded, canonical regular file through the existing native broker.
    if native_resolve(path) != path:
        raise ValueError('Snapshot state file must not be a symlink')
    if host and host.active():
        if read_command(['test', '-f', str(path)], timeout=5).returncode:
            raise ValueError('Snapshot state file is unavailable')
        result = read_command(['head', '-c', str(limit + 1), '--', str(path)], timeout=5)
        if result.returncode:
            raise ValueError('Snapshot state file is unreadable')
        data = result.stdout.encode()
    else:
        if not path.is_file():
            raise ValueError('Snapshot state file is unavailable')
        with path.open('rb') as handle:
            data = handle.read(limit + 1)
    if len(data) > limit:
        raise ValueError('Snapshot state file is too large')
    return data


def snapshot_json(data):
    try:
        return json.loads(data)
    except RecursionError as exc:
        raise ValueError('Snapshot metadata is too deeply nested') from exc


def check_service(data, repo):
    # Only recognize the emitted service header. Do not interpret or run YAML.
    pattern = rf"""\s*services:[ \t]*\r?\n[ \t]+(['"]?){re.escape(repo)}\1:[ \t]*\r?\n"""
    if not re.match(pattern, data.decode('utf-8')):
        raise ValueError('Snapshot override does not describe the expected Compose service')


def regular_workstation_file(path):
    if host and host.active():
        return read_command(['test', '-f', str(path)], timeout=5).returncode == 0
    return path.is_file()


def snapshot_file_present(path):
    """Only a genuinely absent file permits fallback, not an invalid original."""
    if host and host.active():
        if regular_workstation_file(path):
            return True
        result = read_command(['env', 'LC_ALL=C', 'ls', '-dn', '--', str(path)], timeout=5)
        if result.returncode and result.stderr.rstrip().endswith(': No such file or directory'):
            return False
        raise ValueError('Cannot validate the original snapshot file')
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return False
    if not stat.S_ISREG(mode):
        raise ValueError('Not a regular snapshot file')
    return True


def snapshot_identity(name, row, env):
    directory, repo, _ = bench_identity(name)
    ref = row['Config']['Image']
    suffix = re.fullmatch(rf'{re.escape(SNAPSHOT_PREFIX + repo)}:before-path-change-([a-f0-9]{{12}})', ref)
    labels = row['Config'].get('Labels') or {}
    label = 'com.docker.compose.'
    if not suffix or labels.get(label + 'project') != 'sys-benches' or labels.get(label + 'service') != repo:
        raise ValueError('Snapshot does not belong to the expected Compose service')
    working = Path(labels.get(label + 'project.working_dir') or '.')
    files = [Path(item) for item in (labels.get(label + 'project.config_files') or '').split(',')]
    if (not working.is_absolute() or native_resolve(working) != working
            or not working.is_relative_to(directory) or len(files) != 3
            or files[0].parent != working or files[0].suffix not in ('.yml', '.yaml')
            or not all(file.is_absolute() for file in files)):
        raise ValueError('Snapshot does not match this bench checkout')
    base, migration, pin = files
    origin = suffix[1]
    if (migration.name != f'docker-compose.openbenches.{repo}.{origin}.yml'
            or pin != migration.with_name(f'docker-compose.openbenches-state.{repo}.{origin}.json')
            or native_resolve(base) != base or '..' in migration.parts):
        raise ValueError('Snapshot does not match the saved migration state')
    have_pin = snapshot_file_present(pin)
    have_override = snapshot_file_present(migration)
    # The native Tools broker cannot resolve a leaf under a missing parent.
    if have_override:
        check_service(migration_data(migration, MAX_OVERRIDE_BYTES), repo)
    if have_pin:
        saved = snapshot_json(migration_data(pin, MAX_RECOVERY_BYTES))
        if saved != {'services': {repo: {'image': ref}}}:
            raise ValueError('Snapshot does not match the saved migration state')
    if not regular_workstation_file(base):
        raise ValueError('Snapshot Compose files are unavailable')
    image_id = row.get('Image', '')
    container_id = row.get('Id', '')
    if not re.fullmatch(r'sha256:[a-f0-9]{64}', image_id) or not re.fullmatch(r'[a-f0-9]{64}', container_id):
        raise ValueError('Snapshot image or container identity is invalid')
    inspected = read_command(['docker', 'image', 'inspect', '--format', '{{.Id}}', ref], env=env)
    if inspected.returncode or inspected.stdout.strip() != image_id:
        raise ValueError('Snapshot image tag no longer points to the container image')
    evidence = {'schemaVersion': 1, 'bench': name, 'checkout': str(directory), 'containerId': container_id,
                'imageId': image_id, 'snapshot': ref, 'stateFile': str(pin)}
    return evidence, migration, have_pin and have_override


def snapshot_evidence(name, row, env):
    evidence, _, complete = snapshot_identity(name, row, env)
    if not complete:
        raise ValueError('Snapshot files missing; use Repair with a verified backup')
    return evidence


def stopped_snapshot(row):
    state = row.get('State', {})
    restart = row.get('HostConfig', {}).get('RestartPolicy', {}).get('Name')
    return (state.get('Status') in ('created', 'exited') and state.get('Running') is False
            and restart == 'no')


def recovery_record(evidence):
    directory = Path.home() / '.local/state/workbenches/bench-recovery'
    checkout = hashlib.sha256(evidence['checkout'].encode()).hexdigest()[:16]
    return directory / f"{evidence['bench']}.{checkout}.json"


def snapshot_directory(kind):
    return Path.home() / '.local/state/openbenches' / kind


def repair_record(evidence):
    return snapshot_directory('snapshot-records') / f"{evidence['bench']}.{evidence['containerId']}.json"


def private_directory(path):
    info = path.lstat()
    if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid()
            or info.st_mode & 0o077 or path.resolve(strict=True) != path):
        raise ValueError('Snapshot records require a private, non-linked directory')


def private_data(path, limit):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as handle:
        info = os.fstat(handle.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_mode & 0o077 or info.st_size > limit):
            raise ValueError('Unsafe snapshot file')
        data = handle.read(limit + 1)
        if not data or len(data) > limit:
            raise ValueError('Invalid snapshot file size')
        return data


def checked_import(evidence, migration):
    directory = snapshot_directory('snapshot-import')
    private_directory(directory)
    pin = private_data(directory / Path(evidence['stateFile']).name, MAX_RECOVERY_BYTES)
    repo = SNAPSHOT_BENCHES[evidence['bench']]
    if snapshot_json(pin) != {'services': {repo: {'image': evidence['snapshot']}}}:
        raise ValueError('Backup pin does not match the snapshot')
    check_service(private_data(directory / migration.name, MAX_OVERRIDE_BYTES), repo)


def inspect_snapshot(name, env):
    repo = SNAPSHOT_BENCHES.get(name)
    if not repo:
        raise ValueError('Unsupported snapshot bench')
    result = read_command(['docker', 'container', 'inspect', repo], env=env)
    if result.returncode:
        raise ValueError('Could not inspect the selected snapshot')
    return snapshot_candidate(name, json.loads(result.stdout))


def repair_bench(name):
    """Verify migration metadata only. Running containers remain protected."""
    env = local_docker_environment()
    row = inspect_snapshot(name, env)
    if not row:
        raise ValueError('No retained migration snapshot')
    evidence, migration, complete = snapshot_identity(name, row, env)
    record = repair_record(evidence)
    if repair_matches(evidence):
        return
    if not complete:
        try:
            checked_import(evidence, migration)
        except (OSError, ValueError) as exc:
            raise ValueError('Provide both matching private backup files in '
                             '~/.local/state/openbenches/snapshot-import/') from exc
    current = inspect_snapshot(name, env)
    if not current or snapshot_identity(name, current, env) != (evidence, migration, complete):
        raise ValueError('Snapshot changed during verification')
    record.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    private_directory(record.parent)
    write_record(record, evidence)


def repair_matches(evidence):
    record = repair_record(evidence)
    try:
        private_directory(record.parent)
    except FileNotFoundError:
        return False
    return recovery_record_matches(record, evidence)


def snapshot_status(name, row, env):
    evidence, _, complete = snapshot_identity(name, row, env)
    if recovery_record_matches(recovery_record(evidence), evidence):
        return 'snapshot preserved'
    if repair_matches(evidence):
        return 'snapshot verified'
    if not complete:
        return 'snapshot missing'
    return 'snapshot recoverable' if stopped_snapshot(row) else 'snapshot protected'


def recovery_record_matches(path, evidence):
    try:
        return snapshot_json(private_data(path, MAX_RECOVERY_BYTES)) == evidence
    except (OSError, ValueError):
        return False


def recover_bench(name):
    """Record verified ownership only; never grant normal lifecycle actions."""
    env = local_docker_environment()
    _, rows = docker_inventory(env)
    row = snapshot_candidate(name, rows)
    if not row or not stopped_snapshot(row):
        raise ValueError('No stopped migration snapshot can be recovered; nothing changed')
    evidence = snapshot_evidence(name, row, env)
    record = recovery_record(evidence)
    if recovery_record_matches(record, evidence):
        return
    record.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = record.parent.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError('Snapshot recovery requires a private state directory')
    write_record(record, evidence)


def write_record(record, evidence):
    # Publish one private, atomic record; the installed container stays intact.
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=record.parent, prefix='.recovery-', delete=False) as handle:
            temporary = Path(handle.name)
            handle.write(json.dumps(evidence, sort_keys=True).encode() + b'\n')
        temporary.replace(record)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def bench_statuses(include_legacy_rust=False):
    names = list(json.loads((ROOT / 'config/bench-config.json').read_text())['benches'])
    if include_legacy_rust and 'rustBench' not in names:
        names.append('rustBench')
    try:
        env = local_docker_environment()
        inventory = docker_inventory(env)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        for name in names:
            print(name + '\tneeds docker')
        return
    for name in names:
        try:
            images, containers = bench_resources(name, inventory)
            _, repo, _ = bench_identity(name)
            user = os.environ.get('USER') or getpass.getuser()
            state = 'installed' if containers or repo + ':' + user in images else ('image only' if images else 'needs setup')
        except ValueError:
            state = 'needs check'
            row = snapshot_candidate(name, inventory[1])
            if row:
                try:
                    state = snapshot_status(name, row, env)
                except (OSError, ValueError, subprocess.TimeoutExpired):
                    state = 'snapshot unverified'
        print(name + '\t' + state)


def uninstall_bench(name):
    # Do not mutate a remote Docker host using local checkout metadata.
    env = local_docker_environment()
    inventory = docker_inventory(env=env)
    images, containers = bench_resources(name, inventory)
    ids = [row['Id'] for row in containers]
    if any(row.get('Config', {}).get('Image') in images and row['Id'] not in ids for row in inventory[1]):
        raise ValueError('Another container uses a selected image; its container and image were preserved')
    print(f'Uninstalling {name}: {len(ids)} container(s), {len(images)} image tag(s).')
    for row in containers:
        if row.get('State', {}).get('Running'):
            apply_command(['docker', 'container', 'stop', '--time', '10', row['Id']], env=env)
        apply_command(['docker', 'container', 'rm', row['Id']], env=env)
    if images:
        apply_command(['docker', 'image', 'rm', *sorted(images)], env=env)
    remaining_images, remaining_containers = bench_resources(name, docker_inventory(env=env))
    if remaining_images or remaining_containers:
        raise ValueError('Bench artifacts remain; refresh and retry')
    print(f'{name} uninstalled. Checkout, projects, credentials, volumes, and shared base images were preserved.')


def tool_statuses():
    """One native callback session for the entire workstation tool inventory."""
    import profile_credentials
    original_which = globals()['native_which']
    original_snaps = globals()['snap_packages']
    globals()['native_which'] = functools.lru_cache(maxsize=None)(original_which)
    globals()['snap_packages'] = functools.lru_cache(maxsize=None)(original_snaps)
    providers = {'claude_cli': 'claude', 'codex_cli': 'codex', 'pi_cli': 'pi', 'opencode_cli': 'omniroute'}
    try:
        for component in COMMANDS:
            try:
                status = 'installed' if tool_installed(component) else 'not installed'
                if status == 'installed' and component in providers and profile_credentials.status(providers[component]) != 0:
                    status = 'needs creds'
            except (OSError, ValueError, subprocess.TimeoutExpired):
                status = 'needs check'
            print(component + '\t' + status, flush=True)
    finally:
        globals()['native_which'] = original_which
        globals()['snap_packages'] = original_snaps


def main():
    cancellation_signals()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('tool-status', 'tool-statuses', 'bench-statuses',
                                           'recover-bench', 'repair-bench', 'uninstall'))
    parser.add_argument('component', nargs='?')
    parser.add_argument('--include-legacy-rust', action='store_true')
    args = parser.parse_args()
    if args.action not in ('bench-statuses', 'tool-statuses') and not args.component:
        parser.error('this action requires a component')
    if args.action == 'tool-statuses':
        tool_statuses()
    elif args.action == 'bench-statuses':
        bench_statuses(args.include_legacy_rust)
    elif args.action == 'tool-status':
        print('installed' if tool_installed(args.component) else 'not installed')
    elif args.action == 'repair-bench':
        repair_bench(args.component)
        print('Snapshot verified. Only local metadata was saved; Docker was not changed.')
    elif args.action == 'recover-bench':
        recover_bench(args.component)
        print('Snapshot preserved. Container, mounts, volumes, and rollback image were not changed.')
    elif args.component.startswith('bench_'):
        uninstall_bench(args.component[6:])
    else:
        uninstall_tool(args.component)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
        print(f'Component change needs attention: {error}', file=sys.stderr)
        sys.exit(1)
