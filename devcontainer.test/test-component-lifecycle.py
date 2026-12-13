#!/usr/bin/env python3
"""Install/uninstall/reinstall evidence through an isolated declared Docker bench."""
import json
import os
from pathlib import Path
import pty
import re
import select
import shutil
import subprocess
import tempfile
import time

SOURCE = Path('/source')


def run(argv, **kwargs):
    return subprocess.run(argv, check=True, capture_output=True, text=True, timeout=60, **kwargs).stdout.strip()


def setup_tui(repo, keys, env, expected_status=0, quit_after=None):
    master, slave = pty.openpty()
    process = subprocess.Popen(['bash', str(repo / 'setup.sh')], cwd=repo, env=env,
                               stdin=slave, stdout=slave, stderr=slave, start_new_session=True)
    os.close(slave)
    output = b''; submitted = False; terminal_closed = False; recovery_seen = False
    deadline = time.monotonic() + 90
    try:
        while time.monotonic() < deadline:
            ready, _, _ = select.select([master], [], [], 0.2)
            if ready:
                try: chunk = os.read(master, 65536)
                except OSError:
                    terminal_closed = True
                    break
                if not chunk:
                    terminal_closed = True
                    break
                output += chunk
                text = re.sub(rb'\x1b\[[0-?]*[ -/]*[@-~]', b'', output)
                if b'Navigation:' in text and re.search(rb'REQUIREMENTS \xc2\xb7 (\d+)/\1 ready', text) and not submitted:
                    os.write(master, keys); submitted = True
                if submitted and quit_after and quit_after in text and not recovery_seen:
                    recovery_seen = True
                    os.write(master, b'Q')
            if process.poll() is not None and not ready: break
        # PTY EOF can arrive before the kernel reports the child exit. Reap it
        # before deciding that setup hung; keep the bounded wait for real hangs.
        if terminal_closed and process.poll() is None:
            try: process.wait(timeout=5)
            except subprocess.TimeoutExpired: pass
        if process.poll() is None:
            process.kill()
            raise AssertionError('Setup did not finish: ' + output.decode(errors='replace')[-2500:])
        assert process.wait() == expected_status, output.decode(errors='replace')[-3500:]
        assert submitted
        assert quit_after is None or recovery_seen
        return output.decode(errors='replace')
    finally:
        if process.poll() is None: process.kill(); process.wait()
        os.close(master)


def verify_snapshot_recovery(repo, env, directory, projects, volume):
    # Runs only after main has asserted an isolated Docker engine. Retain a
    # running fixture from the ordinary lifecycle case as a non-target sentinel.
    benches = {'365Bench': 'm365-bench', 'cloudBench': 'cloud-bench'}
    (repo / 'config/bench-config.json').write_text(json.dumps({'benches': {
        name: {'path': 'sysBenches/' + name, 'url': f'https://github.com/opensoft/{name}.git'} for name in benches
    }}))
    saved = directory / 'migration-state'
    saved.mkdir()
    runtime = ['docker', '--host', 'unix:///var/run/docker.sock']

    def inspect(name):
        return json.loads(run(runtime + ['container', 'inspect', name]))[0]

    def status():
        output = run(['python3', 'scripts/setup-components.py', 'bench-statuses'], cwd=repo, env=env)
        return dict(line.split('\t', 1) for line in output.splitlines())

    def docker_timestamp():
        seconds, nanos = divmod(time.time_ns(), 10**9)
        return f'{seconds}.{nanos:09d}'

    def verify_preserved(container, before, since):
        after = inspect(container)
        for key in ('Id', 'Name', 'Image', 'Config', 'HostConfig', 'RestartCount'):
            assert after[key] == before[key], f'{container} changed its {key}'
        # Docker can enumerate the same mount points in a different order.
        mounts = lambda row: sorted(row['Mounts'], key=lambda item: item['Destination'])
        assert mounts(after) == mounts(before), f'{container} changed bind or volume mounts'
        assert after['NetworkSettings']['Networks'] == before['NetworkSettings']['Networks']
        for key in ('Status', 'Running', 'Paused', 'Restarting', 'Pid', 'StartedAt', 'FinishedAt'):
            assert after['State'][key] == before['State'][key], f'{container} changed its {key}'
        events = run(runtime + ['events', '--since', since, '--until', docker_timestamp(),
                               '--filter', 'type=container', '--filter', f'container={before["Id"]}',
                               '--format', '{{.Action}}'])
        assert not events, f'{container} had Docker container events: {events}'

    candidates = {}
    sentinel = inspect('py-bench')
    started = docker_timestamp()
    for name, container in benches.items():
        checkout = repo / 'sysBenches' / name / 'devcontainer.example'
        checkout.mkdir(parents=True)
        run(['git', 'init', '-q', str(checkout.parent)])
        run(['git', '-C', str(checkout.parent), 'remote', 'add', 'origin', f'https://github.com/opensoft/{name}.git'])
        original = run(runtime + ['create', '--name', 'fixture-original-' + container, 'busybox:1.37.0',
                                 'sh', '-c', 'printf preserved >/snapshot-marker'])
        run(runtime + ['start', '--attach', original])
        assert inspect(original)['State']['Status'] == 'exited'
        tag = f'localhost/openbenches-local-state/{container}:before-path-change-{original[:12]}'
        # The fixture is already stopped; avoid pause flags that differ across CLIs.
        commit = subprocess.run(runtime + ['commit', original, tag], capture_output=True, text=True, timeout=60)
        assert commit.returncode == 0, commit.stderr
        snapshot = commit.stdout.strip()
        files = [checkout / 'docker-compose.yml',
                 saved / f'docker-compose.openbenches.{container}.{original[:12]}.yml',
                 saved / f'docker-compose.openbenches-state.{container}.{original[:12]}.json']
        for path in files[:2]:
            path.write_text(f'services:\n  {container}:\n    image: busybox:1.37.0\n')
        files[2].write_text(json.dumps({'services': {container: {'image': tag}}}))
        labels = {'project': 'sys-benches', 'service': container, 'project.working_dir': str(checkout),
                  'project.config_files': ','.join(map(str, files))}
        label_args = [arg for key, value in labels.items() for arg in ('--label', f'com.docker.compose.{key}={value}')]
        run(runtime + ['create', '--name', container, '--restart', 'no', *label_args,
                       '--mount', f'type=bind,src={projects},dst=/workspace/projects',
                       '--mount', f'type=volume,src={volume},dst=/data', tag, 'sleep', '3600'])
        record = inspect(container)
        assert record['State']['Status'] == 'created' and record['Image'] == snapshot, record['State']
        candidates[container] = (tag, snapshot, record, files[2], docker_timestamp())

    assert status() == {name: 'snapshot recoverable' for name in benches}
    for index, (name, container) in enumerate(benches.items()):
        tag, snapshot, before, pin, since = candidates[container]
        output = setup_tui(repo, b'\x1b[B' * index + b' ', env, expected_status=130,
                           quit_after=b'Recovered (preserved)')
        assert 'Space: Recover existing bench' in output
        verify_preserved(container, before, since)
        assert run(runtime + ['image', 'inspect', '--format', '{{.Id}}', tag]) == snapshot
        assert json.loads(pin.read_text()) == {'services': {container: {'image': tag}}}
        assert status()[name] == 'snapshot preserved'
        print(f'PASS stopped {container} recovery through setup: container, mounts, and rollback unchanged', flush=True)

    # Simulate loss of the storage mount, with a private backup but no old receipt.
    repair_env = dict(env, HOME=str(directory / 'repair-home'))
    imports = Path(repair_env['HOME']) / '.local/state/openbenches/snapshot-import'
    imports.mkdir(mode=0o700, parents=True)
    for source in saved.iterdir():
        source.chmod(0o600)
        source.rename(imports / source.name)
    saved.rmdir()
    for index, (name, container) in enumerate(benches.items()):
        _, _, before, _, since = candidates[container]
        if container == 'm365-bench':
            run(runtime + ['start', container])
            before = inspect(container)
            assert before['State']['Running'] and before['State']['Pid'] > 0
            since = docker_timestamp()
        output = setup_tui(repo, b'\x1b[B' * index + b' ', repair_env, expected_status=130,
                           quit_after=f'{name} · Verified (protected)'.encode())
        assert 'Space: Repair from backup' in output
        verify_preserved(container, before, since)
    imports.rename(imports.with_name('offline'))
    inventory = run(['python3', 'scripts/setup-components.py', 'bench-statuses'], cwd=repo, env=repair_env)
    assert dict(line.split('\t', 1) for line in inventory.splitlines()) == {
        name: 'snapshot verified' for name in benches}
    print('PASS durable repairs with original and import storage offline', flush=True)

    tag, _, cloud, _, _ = candidates['cloud-bench']
    run(runtime + ['rename', cloud['Id'], 'fixture-retained-cloud-bench'])
    run(runtime + ['create', '--name', 'cloud-bench', '--restart', 'no', tag, 'true'])
    foreign = inspect('cloud-bench')
    foreign_since = docker_timestamp()
    assert status()['cloudBench'] == 'snapshot unverified'
    result = subprocess.run(['python3', 'scripts/setup-components.py', 'recover-bench', 'cloudBench'],
                            cwd=repo, env=env, capture_output=True, text=True, timeout=30)
    assert result.returncode != 0
    verify_preserved('cloud-bench', foreign, foreign_since)
    assert inspect('fixture-retained-cloud-bench')['Id'] == cloud['Id']
    verify_preserved('py-bench', sentinel, started)
    print('PASS foreign same-name container refused; retained snapshot and unrelated running bench preserved', flush=True)


def main():
    assert os.environ.get('WORKBENCHES_LIFECYCLE_TEST') == '1', 'Run through the declared component-lifecycle service'
    assert not run(['docker', 'ps', '-aq']), 'This test requires an empty isolated Docker engine'
    with tempfile.TemporaryDirectory(prefix='component-lifecycle-') as temporary:
        directory = Path(temporary); home = directory / 'home'; home.mkdir()
        repo = directory / 'workBenches'; repo.mkdir()
        shutil.copytree(SOURCE / 'scripts', repo / 'scripts', ignore=shutil.ignore_patterns('__pycache__'))
        shutil.copytree(SOURCE / 'config', repo / 'config')
        shutil.copytree(SOURCE / 'credential-container', repo / 'credential-container', ignore=shutil.ignore_patterns('__pycache__'))
        for name in ('setup.sh', 'bootstrap.sh'): shutil.copy(SOURCE / name, repo / name)
        (repo / 'config/bench-config.json').write_text(json.dumps({'benches': {'pyBench': {'path': 'devBenches/pyBench', 'url': 'https://github.com/opensoft/pyBench.git'}}}))
        checkout = repo / 'devBenches/pyBench'; checkout.mkdir(parents=True)
        run(['git', 'init', '-q', str(checkout)])
        run(['git', '-C', str(checkout), 'remote', 'add', 'origin', 'https://github.com/opensoft/pyBench.git'])
        (checkout / '.devcontainer').mkdir()
        note = checkout / 'local-work.txt'; note.write_text('preserve local work')
        projects = home / 'projects'; projects.mkdir()
        project = projects / 'project.txt'; project.write_text('preserve project')
        credential = home / '.codex/auth.json'; credential.parent.mkdir()
        credential.write_text('{"OPENAI_API_KEY":"sk-test-invalid-lifecycle-fixture"}')
        credential.chmod(0o600)
        env = dict(os.environ, HOME=str(home), USER='node', XDG_CONFIG_HOME=str(home / '.config'),
                   XDG_DATA_HOME=str(home / '.local/share'), AGENT_PROTOCOL_ROOT=str(home / '.agents'),
                   PATH=str(home / '.local/bin') + ':' + os.environ['PATH'], TERM='xterm', WORKBENCHES_TEST_NATIVE_TOOLS='1',
                   npm_config_prefix=str(home / '.local'))
        package = directory / 'codex-fixture'; package.mkdir()
        (package / 'package.json').write_text(json.dumps({'name': '@openai/codex', 'version': '0.0.0', 'bin': {'codex': 'cli.js'}}))
        (package / 'cli.js').write_text('#!/usr/bin/env node\nconsole.log("fixture Codex CLI");\n')
        run(['npm', 'install', '--global', '--ignore-scripts', str(package)], env=env)
        run(['docker', 'pull', 'busybox:1.37.0'])
        run(['docker', 'tag', 'busybox:1.37.0', 'workbench-base:latest'])
        run(['docker', 'tag', 'busybox:1.37.0', 'dev-bench-base:latest'])
        volume = 'component-lifecycle-data'
        run(['docker', 'volume', 'create', volume])
        run(['docker', 'run', '--rm', '--mount', f'type=volume,src={volume},dst=/data', 'busybox:1.37.0', 'sh', '-c', 'echo preserve-volume > /data/marker'])

        def install_runtime():
            for tag in ('latest', 'node'):
                run(['docker', 'tag', 'busybox:1.37.0', 'py-bench:' + tag])
            run(['docker', 'run', '-d', '--name', 'py-bench', '--label',
                 'com.docker.compose.project.working_dir=' + str(checkout),
                 '--mount', f'type=bind,src={projects},dst=/workspace/projects',
                 '--mount', f'type=volume,src={volume},dst=/data',
                 'py-bench:node', 'sleep', '3600'])

        def statuses():
            command = 'source scripts/interactive-setup.sh; init_components; load_statuses; printf "%s:%s\\n" "${component_status[bench_pyBench]}" "${component_status[codex_cli]}"'
            return run(['bash', '-c', command], cwd=repo, env=env).splitlines()[-1]

        install_runtime()
        initial = statuses()
        assert initial == 'installed:installed', initial
        requirements_output = setup_tui(repo, b'PQ', env, expected_status=130)
        for text in ('workBenches v', 'Linux', 'REQUIREMENTS', 'Docker', 'REQUIRED SOFTWARE',
                     'OPTIONAL VAULT', 'Vault', 'G Profiles', 'Setup cancelled'):
            assert text in requirements_output, requirements_output[-3500:]
        profiles_output = setup_tui(repo, b'GQ', env, expected_status=130)
        for text in ('PERSONAL & COMPANY IDENTITIES', 'Personal & companies',
                     'Workstation account', 'AI accounts', 'Setup cancelled'):
            assert text in profiles_output, profiles_output[-3500:]
        assert statuses() == initial, 'Browsing Requirements/Profiles must not change installed components'
        # Remove a running bench and the npm CLI in one real setup.sh TUI plan.
        output = setup_tui(repo, b'D\x1b[C\x1b[B\x1b[BD\n', env)
        assert 'pyBench uninstalled' in output, output[-2500:]
        assert 'All selected changes completed successfully' in output
        assert statuses() == 'needs setup:not installed'
        assert not run(['docker', 'ps', '-aq'])
        for tag in ('latest', 'node'):
            assert subprocess.run(['docker', 'image', 'inspect', 'py-bench:' + tag], capture_output=True).returncode != 0
        assert credential.read_text() == '{"OPENAI_API_KEY":"sk-test-invalid-lifecycle-fixture"}'
        assert note.read_text() == 'preserve local work' and project.read_text() == 'preserve project'
        run(['docker', 'image', 'inspect', 'workbench-base:latest', 'dev-bench-base:latest'])
        assert run(['docker', 'run', '--rm', '--mount', f'type=volume,src={volume},dst=/data', 'busybox:1.37.0', 'cat', '/data/marker']) == 'preserve-volume'
        setup_tui(repo, b'\n', env)  # No selection remains a no-op.
        install_runtime()
        run(['npm', 'install', '--global', '--ignore-scripts', str(package)], env=env)
        assert statuses() == 'installed:installed'
        assert note.is_file() and project.is_file() and credential.is_file()
        print('PASS live setup.sh uninstall/reinstall detection: running bench + npm CLI; source, projects, credentials, shared bases and volume preserved', flush=True)
        verify_snapshot_recovery(repo, env, directory, projects, volume)


if __name__ == '__main__':
    main()
