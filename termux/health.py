"""Wait for this port to serve Places, rather than trusting a spawned PID."""
import json
import sys
import time
from urllib.error import URLError
from urllib.request import ProxyHandler, build_opener


def wait_ready(port, timeout):
    deadline = time.monotonic() + max(0, min(30, timeout))
    opener = build_opener(ProxyHandler({}))
    while True:
        try:
            with opener.open(f"http://127.0.0.1:{port}/health", timeout=1) as response:
                payload = json.load(response)
            if isinstance(payload, dict) and payload.get("ok") is True and payload.get("service") == "places":
                return True
            error = "the endpoint did not report a healthy Places service"
        except (OSError, URLError, ValueError) as exc:
            error = str(exc)
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            print(f"Places on port {port}: {error}", file=sys.stderr)
            return False
        time.sleep(min(0.2, remaining))


if __name__ == "__main__":
    raise SystemExit(0 if wait_ready(int(sys.argv[1]), float(sys.argv[2])) else 1)
