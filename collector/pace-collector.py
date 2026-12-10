#!/usr/bin/env python3
"""Per-user AIPacebar collector. Only normalized limit samples leave this host."""

import argparse
from datetime import datetime, timezone
import fcntl
import json
import math
import os
from pathlib import Path
import re
import selectors
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener

CLOUD = "https://aipacebar.olegb.dev"
SYSTEMD_ENV = Path.home() / ".config" / "aipacebar" / "systemd.env"


class CollectorError(Exception):
    pass


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *_args, **_kwargs):
        return None


def atomic_write(path, content, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as target:
        temporary = Path(target.name)
        try:
            os.fchmod(target.fileno(), mode)
            target.write(content.encode())
            target.flush()
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


def atomic_json(path, value, mode=0o600):
    atomic_write(path, json.dumps(value, ensure_ascii=False, indent=2) + "\n", mode)


def read_json(path):
    with path.open(encoding="utf-8") as source:
        return json.load(source)


def service_paths(environ=None):
    environ = os.environ if environ is None else environ
    previous = {}
    if SYSTEMD_ENV.exists():
        for line in SYSTEMD_ENV.read_text(encoding="utf-8").splitlines():
            name, _, quoted = line.partition("=")
            if name in {"XDG_CONFIG_HOME", "CODEX_HOME"}:
                previous[name] = json.loads(quoted)
    defaults = {"XDG_CONFIG_HOME": Path.home() / ".config", "CODEX_HOME": Path.home() / ".codex"}
    return {name: Path(environ.get(name) or previous.get(name) or default).expanduser().resolve()
            for name, default in defaults.items()}


def write_service_paths(paths):
    values = {name: str(path) for name, path in paths.items()}
    if any(any(ord(char) < 32 or ord(char) == 127 for char in value) for value in values.values()):
        raise CollectorError("Unsupported control character in a configuration path")
    atomic_write(SYSTEMD_ENV, "".join(
        f"{name}={json.dumps(value, ensure_ascii=False)}\n" for name, value in values.items()
    ))


def configure_state(paths):
    global STATE, CONFIG, SNAPSHOT
    STATE = paths["XDG_CONFIG_HOME"] / "aipacebar"
    CONFIG = STATE / "collector.json"
    SNAPSHOT = STATE / "claude-weekly.json"


# Importing the module does not read user configuration. CLI entry points set
# the resolved paths before touching the user's files.
configure_state({"XDG_CONFIG_HOME": Path.home() / ".config"})


def stamp(value):
    return datetime.fromtimestamp(value, timezone.utc).isoformat()


def number(value):
    return type(value) in (int, float) and math.isfinite(value)


def sample(provider, used, resets, observed):
    if not (number(used) and 0 <= used <= 100 and number(resets)
            and number(observed) and 0 < observed < resets <= 253402300799):
        raise CollectorError("Invalid weekly limit")
    return dict(provider=provider, used_percent=used, reset_at=stamp(resets), observed_at=stamp(observed))


def claude_sample(payload, now):
    limits = payload.get("rate_limits") if isinstance(payload, dict) else None
    week = limits.get("seven_day") if isinstance(limits, dict) else None
    if not isinstance(week, dict):
        return None
    try:
        return sample("claude", week.get("used_percentage"), week.get("resets_at"), now)
    except CollectorError:
        return None


def codex_sample(result, now):
    buckets = result.get("rateLimitsByLimitId") or {}
    if not isinstance(buckets, dict):
        buckets = {}
    for limits in (buckets.get("codex"), result.get("rateLimits")):
        if not isinstance(limits, dict):
            continue
        for name in ("primary", "secondary"):
            window = limits.get(name)
            if isinstance(window, dict) and window.get("windowDurationMins") == 10080:
                try:
                    return sample("codex", window.get("usedPercent"), window.get("resetsAt"), now)
                except CollectorError:
                    continue
    raise CollectorError("No current Codex weekly limit")


def read_codex(executable, codex_home=None):
    def send(pipe, *messages):
        pipe.write(b"".join(json.dumps(message).encode() + b"\n" for message in messages))
        pipe.flush()

    environment = None if codex_home is None else {**os.environ, "CODEX_HOME": str(codex_home)}
    with subprocess.Popen([executable, "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, env=environment) as child:
        try:
            deadline = time.monotonic() + 20
            buffer = b""
            initialized = False
            send(child.stdin, dict(id=1, method="initialize", params=dict(
                clientInfo=dict(name="aipacebar_collector", version="1.0"), capabilities=dict(experimentalApi=True))))
            with selectors.DefaultSelector() as selector:
                selector.register(child.stdout, selectors.EVENT_READ)
                while selector.select(max(0, deadline - time.monotonic())):
                    data = os.read(child.stdout.fileno(), 65536)
                    if not data:
                        break
                    buffer += data
                    if len(buffer) > 1048576:
                        raise CollectorError("Codex response too large")
                    while b"\n" in buffer:
                        line, buffer = buffer.split(b"\n", 1)
                        try:
                            reply = json.loads(line)
                        except (ValueError, UnicodeError):
                            continue
                        if not isinstance(reply, dict):
                            continue
                        if not initialized and reply.get("id") == 1:
                            if not isinstance(reply.get("result"), dict):
                                raise CollectorError("Codex initialization failed")
                            initialized = True
                            send(child.stdin, dict(method="initialized"),
                                 dict(id=2, method="account/rateLimits/read", params=dict(excludeResetCreditDetails=True)))
                        if initialized and reply.get("id") == 2:
                            if not isinstance(reply.get("result"), dict):
                                raise CollectorError("Codex did not return limits")
                            return codex_sample(reply["result"], time.time())
                    if time.monotonic() >= deadline:
                        break
            raise CollectorError("Codex did not respond")
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    child.kill()


def cloud(method, endpoint, key=None, body=None):
    headers = {"Content-Type": "application/json"}
    if key is not None:
        headers["Authorization"] = f"Bearer {key}"
    request = Request(f"{CLOUD}/v1/{endpoint}", data=None if body is None else json.dumps(body).encode(),
                      method=method, headers=headers)
    try:
        with build_opener(NoRedirect()).open(request, timeout=10) as response:
            if response.status == 204:
                return None
            return json.load(response)
    except HTTPError as issue:
        raise CollectorError(f"Cloud returned HTTP {issue.code}") from None
    except (URLError, TimeoutError, ValueError):
        raise CollectorError("Cloud request failed") from None


def setup(codex, *, update_codex=False):
    if CONFIG.exists():
        config = read_json(CONFIG)
        if codex and (update_codex or not config.get("codex")) and config.get("codex") != codex:
            atomic_json(CONFIG, {**config, "codex": codex})
        return
    info = cloud("POST", "cloud/accounts", os.environ.get("PACE_ENROLLMENT_KEY"))
    key = info.get("writer_key")
    if not isinstance(key, str) or not re.fullmatch(r"w_[A-Za-z0-9_-]{43}", key):
        raise CollectorError("Cloud did not return a writer key")
    atomic_json(CONFIG, dict(writer_key=key, codex=codex))


def delete_cloud_data():
    if not CONFIG.exists():
        return
    config = read_json(CONFIG)
    if cloud("DELETE", "cloud/account", config["writer_key"]) is not None:
        raise CollectorError("Cloud did not confirm deletion")
    CONFIG.unlink()


def run(config, codex_home=None):
    failures = 0
    for provider in ("codex", "claude"):
        try:
            if provider == "codex":
                executable = config.get("codex")
                if not executable:
                    continue
                reading = read_codex(executable, codex_home)
            else:
                if not SNAPSHOT.exists():
                    print("Claude: waiting for a status line reading")
                    continue
                reading = read_json(SNAPSHOT)
                if datetime.fromisoformat(reading["reset_at"]) <= datetime.now(timezone.utc):
                    print("Claude: waiting for the next weekly window")
                    continue
            result = cloud("PUT", "snapshot", config["writer_key"], reading)
            print(f"{provider}: " + ("published" if result.get("stored") else "already current"))
        except (CollectorError, OSError, ValueError, KeyError, TypeError) as issue:
            failures += 1
            reason = str(issue) if isinstance(issue, CollectorError) else "could not read local data"
            print(f"{provider}: {reason}", file=sys.stderr)
    return int(failures > 0)


def settings_path():
    root = os.environ.get("CLAUDE_CONFIG_DIR")
    return (Path(root).expanduser() if root else Path.home() / ".claude") / "settings.json"


def managed_statusline(value):
    if not isinstance(value, dict) or not isinstance(value.get("command"), str):
        return False
    try:
        invocation = shlex.split(value["command"])
    except ValueError:
        return False
    if len(invocation) == 4 and invocation[-2:] == ["claude-status", "--aipacebar-managed"]:
        return True
    # Recognize the unmarked command installed by the first release.
    return (len(invocation) == 3 and invocation[-1] == "claude-status"
            and Path(invocation[1]).name in {"aipacebar-collector", "pace-collector.py"}
            and Path(invocation[0]).name.startswith("python"))


def previous_statusline():
    for filename in ("claude-statusline-current.json", "claude-statusline-original.json"):
        path = STATE / filename
        if path.exists():
            previous = read_json(path)
            if not managed_statusline(previous):
                return previous
    return None


def setup_claude():
    settings = settings_path()
    value = read_json(settings) if settings.exists() else {}
    previous = value.get("statusLine")
    command = shlex.join([sys.executable, str(Path(__file__).resolve()), "claude-status", "--aipacebar-managed"])
    if isinstance(previous, dict) and previous.get("command") == command:
        return
    options = previous if isinstance(previous, dict) else {}
    if managed_statusline(previous):
        previous = previous_statusline()
    if previous is not None and (not isinstance(previous, dict) or previous.get("type") != "command"
                                 or not isinstance(previous.get("command"), str)):
        raise CollectorError("Unsupported existing Claude status line configuration")
    backup = STATE / "claude-statusline-original.json"
    if not backup.exists():
        atomic_json(backup, previous)
    atomic_json(STATE / "claude-statusline-current.json", previous)
    value["statusLine"] = {**options, "type": "command", "command": command}
    mode = (settings.stat().st_mode & 0o777) if settings.exists() else 0o600
    atomic_json(settings.resolve(), value, mode)


def statusline():
    data = sys.stdin.buffer.read()
    try:
        reading = claude_sample(json.loads(data), time.time())
        if reading:
            atomic_json(SNAPSHOT, reading)
    except (OSError, ValueError):
        pass
    previous = previous_statusline()
    if previous and previous["command"]:
        return subprocess.run(previous["command"], input=data, shell=True, check=False).returncode
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    init = sub.add_parser("init")
    init.add_argument("--codex")
    for name in ("run", "pair", "setup-claude", "check-codex"):
        sub.add_parser(name)
    sub.add_parser("delete-cloud-data", help="Delete this user's cloud readings and disconnect all paired iPhones")
    sub.add_parser("claude-status").add_argument("--aipacebar-managed", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    try:
        # Polling and pairing use the profile captured by init, including in an
        # interactive shell that happens to select a different Codex home.
        paths = service_paths(os.environ if args.command in {"init", "check-codex"} else {})
        configure_state(paths)
        if args.command == "claude-status":
            return statusline()
        if args.command == "setup-claude":
            setup_claude()
            return 0
        if args.command == "check-codex":
            executable = shutil.which("codex")
            if not executable:
                raise CollectorError("Codex executable not found")
            read_codex(executable, paths["CODEX_HOME"])
            print("Codex weekly limit available")
            return 0
        STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
        with (STATE / "collector.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if args.command == "init":
                codex = shutil.which(os.path.expanduser(args.codex) if args.codex else "codex")
                if args.codex and not codex:
                    raise CollectorError("Specified Codex executable not found")
                setup(os.path.abspath(codex) if codex else None, update_codex=args.codex is not None)
                write_service_paths(paths)
                return 0
            if args.command == "delete-cloud-data":
                delete_cloud_data()
                print("Cloud sync is off")
                return 0
            if args.command == "run" and not CONFIG.exists():
                print("Cloud sync is not configured")
                return 0
            config = read_json(CONFIG)
            if args.command == "pair":
                value = cloud("POST", "pairing/start", config["writer_key"])
                print(value["code"])
                return 0
            return run(config, paths["CODEX_HOME"])
    except (OSError, CollectorError, ValueError, KeyError, TypeError) as issue:
        reason = str(issue) if isinstance(issue, CollectorError) else "could not load or save collector data"
        print(reason, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
