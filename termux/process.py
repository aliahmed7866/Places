"""Find this Places instance even after its saved PID is lost or reused."""
import os
from pathlib import Path
import re
import sys


def matches(pid, script, port, data):
    proc = Path("/proc", str(pid))
    try:
        args = (proc / "cmdline").read_bytes().rstrip(b"\0").split(b"\0")
        if len(args) != 2 or not re.fullmatch(r"python[\d.]*", Path(os.fsdecode(args[0])).name):
            return False
        entry = Path(os.fsdecode(args[1]))
        if not entry.is_absolute():
            entry = (proc / "cwd").readlink() / entry
        if entry.resolve() != script:
            return False
        env = dict(pair.split(b"=", 1) for pair in (proc / "environ").read_bytes().split(b"\0") if b"=" in pair)
        return env.get(b"PLACES_PORT", b"8084") == port and Path(os.fsdecode(
            env.get(b"PLACES_DATA_DIR", os.fsencode(Path.home() / ".local/share/places")))).resolve() == data
    except (OSError, ValueError, RuntimeError):
        return False


if __name__ == "__main__":
    _, root, port, data, *candidate = sys.argv
    paths = candidate or (p.name for p in Path("/proc").iterdir())
    for pid in paths:
        if pid.isdigit() and int(pid) > 1 and matches(pid, (Path(root) / "app.py").resolve(),
                                                      os.fsencode(port), Path(data).resolve()):
            print(pid)
