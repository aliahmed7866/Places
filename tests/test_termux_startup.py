import os
from pathlib import Path
import shlex
import shutil
import socket
import subprocess
import sys

import pytest

ROOT = Path(__file__).resolve().parents[1]

# A small supervisor stand-in executes the generated service script. Real Flask,
# saved configuration, process discovery, HTTP health and stop markers are used.
SV = '''import os, pathlib, signal, subprocess, sys, time
service = pathlib.Path(sys.argv[-1])
action = sys.argv[-2]
if not pathlib.Path(os.environ['PREFIX'], 'daemon-ready').exists():
    sys.exit(1)
pidfile = service / 'test.pid'
def running():
    try:
        return bool(pathlib.Path('/proc', pidfile.read_text(), 'cmdline').read_bytes())
    except OSError:
        return False
if action == 'status':
    print('run: places' if running() else 'down: places')
elif action == 'stop':
    if running():
        os.kill(int(pidfile.read_text()), signal.SIGTERM)
        for _ in range(100):
            if not running(): break
            time.sleep(.02)
elif action == 'start':
    if not running():
        process = subprocess.Popen(['bash', str(service / 'run')], stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        pidfile.write_text(str(process.pid))
else:
    raise RuntimeError(action)
'''


@pytest.fixture
def runtime(tmp_path):
    from termux.register import install
    root = tmp_path / 'Places checkout'
    shutil.copytree(ROOT / 'termux', root / 'termux')
    shutil.copy(ROOT / 'app.py', root / 'app.py')
    venv = root / '.venv/bin'
    venv.mkdir(parents=True)
    python = venv / 'python'
    python.write_text('#!/bin/sh\nexec ' + shlex.quote(sys.executable) + ' "$@"\n')
    python.chmod(0o700)
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    install(tmp_path, root, {'PLACES_PORT': str(port)})
    env = {k: v for k, v in os.environ.items() if not k.startswith('PLACES_')}
    env.update(HOME=str(tmp_path), PLACES_START_TIMEOUT='1.5')
    env.pop('PREFIX', None)
    env.pop('SVDIR', None)
    def run(action, **overrides):
        return subprocess.run(['bash', str(root / 'termux/run.sh'), action],
            env={**env, **overrides}, capture_output=True, text=True, timeout=15)
    yield root, env, port, run
    run('stop')


def supervise(root, env):
    prefix = root.parent / 'prefix'
    bin_dir = prefix / 'bin'
    bin_dir.mkdir(parents=True)
    (bin_dir / 'bash').symlink_to(shutil.which('bash'))
    sv = bin_dir / 'sv'
    sv.write_text('#!' + sys.executable + '\n' + SV)
    sv.chmod(0o700)
    daemon = bin_dir / 'service-daemon'
    daemon.write_text('#!/bin/sh\n[ "$SVDIR" = "$PREFIX/var/service" ] || exit 7\ntouch "$PREFIX/daemon-ready"\n')
    daemon.chmod(0o700)
    env.update(PREFIX=str(prefix), PATH=str(bin_dir) + ':' + env['PATH'])
    return prefix / 'var/service/places'


def test_supervised_start_repairs_script_and_preserves_saved_port(runtime):
    root, env, port, run = runtime
    service = supervise(root, env)
    service.mkdir(parents=True)
    (service / 'run').write_text('#!/bin/sh\nexit 1\n')
    started = run('start')
    assert started.returncode == 0, started.stdout + started.stderr
    assert f'Places ready at http://127.0.0.1:{port}' in started.stdout
    assert f'PLACES_PORT={port}' in (service / 'run').read_text()
    pid = (service / 'test.pid').read_text()
    assert run('start').returncode == 0
    assert (service / 'test.pid').read_text() == pid
    assert run('stop').returncode == 0
    assert (root.parent / '.local/state/places/down').exists()
    assert (service / 'down').exists()
    assert run('boot').returncode == 0
    assert run('status').returncode == 1
    assert run('start').returncode == 0


@pytest.mark.parametrize('supervised', [False, True])
def test_failed_app_is_never_reported_ready(runtime, supervised):
    root, env, port, run = runtime
    if supervised:
        supervise(root, env)
    (root / 'app.py').write_text('raise RuntimeError("startup regression example")\n')
    result = run('start')
    assert result.returncode != 0
    assert f'Places on port {port}' in result.stderr
    assert 'startup regression example' in result.stderr
    assert 'Places ready' not in result.stdout


def test_registry_port_mismatch_reports_repair_before_start(runtime):
    root, env, port, run = runtime
    result = run('start', PLACES_PORT=str(port + 1))
    assert result.returncode != 0
    assert f'Hub requested {port + 1}' in result.stderr
    assert 'termux/install.sh' in result.stderr
    assert run('status').returncode == 1


def test_preflight_failure_preserves_working_process(runtime):
    root, env, port, run = runtime
    assert run('start').returncode == 0
    python = root / '.venv/bin/python'
    python.write_text('#!/bin/sh\n[ "$1" != -c ] || exit 1\nexec ' + shlex.quote(sys.executable) + ' "$@"\n')
    result = run('restart')
    assert result.returncode != 0
    assert 'dependencies are unavailable' in result.stderr
    assert run('status').returncode == 0


def test_health_rejects_another_app():
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from threading import Thread
    from termux.health import wait_ready
    class OtherApp(BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'{"ok": true, "service": "another-app"}')
        def log_message(self, *args):
            pass
    server = ThreadingHTTPServer(('127.0.0.1', 0), OtherApp)
    thread = Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        assert not wait_ready(server.server_port, 0)
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
