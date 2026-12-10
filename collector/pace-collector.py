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
CLAUDE_USAGE_URL = "https://api.anthropic.com/api/oauth/usage"
CLAUDE_POLL_INTERVAL = 300
SYSTEMD_ENV = Path.home() / ".config" / "aipacebar" / "systemd.env"


class CollectorError(Exception):
    pass


class ClaudeAuthError(CollectorError):
    pass


class ClaudeRateLimit(CollectorError):
    def __init__(self, retry_after):
        super().__init__("Anthropic asked to slow down usage polling")
        self.retry_after = retry_after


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
            if name in {"XDG_CONFIG_HOME", "CODEX_HOME", "CLAUDE_CONFIG_DIR"}:
                previous[name] = json.loads(quoted)
    defaults = {"XDG_CONFIG_HOME": Path.home() / ".config", "CODEX_HOME": Path.home() / ".codex",
                "CLAUDE_CONFIG_DIR": Path.home() / ".claude"}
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
    global STATE, CONFIG, SNAPSHOT, CLAUDE_POLL
    STATE = paths["XDG_CONFIG_HOME"] / "aipacebar"
    CONFIG = STATE / "collector.json"
    SNAPSHOT = STATE / "claude-weekly.json"
    CLAUDE_POLL = STATE / "claude-poll.json"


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


def claude_api_sample(payload, now):
    if not isinstance(payload, dict):
        raise CollectorError("Anthropic returned an invalid usage reply")
    limits = payload.get("limits")
    candidates = [(record, "percent") for record in limits
                  if isinstance(record, dict) and record.get("kind") == "weekly_all"] if isinstance(limits, list) else []
    candidates.append((payload.get("seven_day"), "utilization"))
    for window, field in candidates:
        if not isinstance(window, dict):
            continue
        reset = window.get("resets_at")
        if not isinstance(reset, str):
            continue
        used = window.get(field + "_precise")
        if used is None:
            used = window.get(field)
        try:
            reset = datetime.fromisoformat(reset.replace("Z", "+00:00"))
            if reset.tzinfo is not None:
                return sample("claude", used, reset.timestamp(), now)
        except (ValueError, OverflowError, CollectorError):
            continue
    raise CollectorError("No current Claude weekly limit")


def claude_token(config_dir, now):
    try:
        auth = read_json(config_dir / ".credentials.json")["claudeAiOauth"]
        token, expires = auth["accessToken"], auth.get("expiresAt")
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        raise ClaudeAuthError("Claude Code OAuth credentials not available") from None
    if not isinstance(token, str) or not token:
        raise ClaudeAuthError("Claude Code OAuth credentials not available")
    if number(expires) and expires <= now * 1000:
        raise ClaudeAuthError("Claude Code access token expired")
    return token


def fetch_claude_usage(token):
    request = Request(CLAUDE_USAGE_URL, headers={
        "Authorization": f"Bearer {token}",
        "anthropic-beta": "oauth-2025-04-20",
        "User-Agent": "aipacebar/1.0",
    })
    try:
        with build_opener(NoRedirect()).open(request, timeout=8) as reply:
            return claude_api_sample(json.load(reply), time.time())
    except HTTPError as issue:
        if issue.code == 429:
            retry = issue.headers.get("Retry-After", "")
            seconds = int(retry) if retry.isdecimal() and len(retry) <= 6 else 0
            raise ClaudeRateLimit(max(CLAUDE_POLL_INTERVAL, seconds)) from None
        if issue.code in (401, 403):
            raise ClaudeAuthError(f"Anthropic rejected the Claude Code login (HTTP {issue.code})") from None
        raise CollectorError(f"Anthropic usage returned HTTP {issue.code}") from None
    except (URLError, TimeoutError, ValueError):
        raise CollectorError("Anthropic usage request failed") from None


def refresh_claude_login(executable, config_dir):
    # Let Claude Code own token rotation and its credential-store lock. A local
    # /usage command does not need a model prompt, tools or project hooks.
    environment = {key: value for key, value in os.environ.items()
                   if key not in {"ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL",
                                  "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK",
                                  "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"}}
    environment["CLAUDE_CONFIG_DIR"] = str(config_dir)
    with tempfile.TemporaryDirectory() as directory:
        try:
            subprocess.run(
                [executable, "-p", "/usage", "--output-format", "json", "--tools", "",
                 "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}',
                 "--setting-sources", "", "--no-session-persistence"],
                cwd=directory, env=environment, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL, timeout=24, check=False,
            )
        except (OSError, subprocess.TimeoutExpired):
            # The CLI can persist renewed credentials before finishing /usage.
            # Always re-read its credential store, including after a timeout.
            pass


def claude_live_reading(config_dir, executable):
    token = None
    try:
        token = claude_token(config_dir, time.time())
        return fetch_claude_usage(token)
    except ClaudeAuthError:
        if not executable or not (config_dir / ".credentials.json").exists():
            raise
        refresh_claude_login(executable, config_dir)
        new_token = claude_token(config_dir, time.time())
        if token == new_token:
            raise
        return fetch_claude_usage(new_token)


def claude_reading(config_dir, executable):
    now = time.time()
    try:
        state = read_json(CLAUDE_POLL)
        if not isinstance(state, dict):
            state = {}
    except (OSError, ValueError):
        state = {}
    next_poll = state.get("next_attempt")
    # An earlier process or a corrected clock must not suppress polling indefinitely.
    if not number(next_poll) or not now < next_poll <= now + 86400:
        interval = CLAUDE_POLL_INTERVAL
        try:
            state["reading"] = claude_live_reading(config_dir, executable)
        except (CollectorError, OSError, ValueError) as issue:
            if isinstance(issue, ClaudeRateLimit):
                interval = min(86400, issue.retry_after)
            reason = str(issue) if isinstance(issue, CollectorError) else "could not read local data"
            print(f"Claude: {reason}; retaining the last available reading", file=sys.stderr)
        state["next_attempt"] = time.time() + interval
        atomic_json(CLAUDE_POLL, state)
    candidates = [state.get("reading")]
    try:
        candidates.append(read_json(SNAPSHOT))
    except (OSError, ValueError):
        pass
    valid = []
    for item in candidates:
        try:
            reset = datetime.fromisoformat(item["reset_at"]).timestamp()
            observed = datetime.fromisoformat(item["observed_at"]).timestamp()
            if reset > now and item["provider"] == "claude":
                valid.append((observed, sample("claude", item["used_percent"], reset, observed)))
        except (ValueError, TypeError, KeyError, CollectorError):
            continue
    return max(valid, key=lambda pair: pair[0])[1] if valid else None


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


def setup(codex, *, update_codex=False, claude=None, update_claude=False):
    if CONFIG.exists():
        config = read_json(CONFIG)
        updated = dict(config)
        for field, executable, explicit in (("codex", codex, update_codex), ("claude", claude, update_claude)):
            if executable and (explicit or not config.get(field)):
                updated[field] = executable
        if updated != config:
            atomic_json(CONFIG, updated)
        return
    info = cloud("POST", "cloud/accounts", os.environ.get("PACE_ENROLLMENT_KEY"))
    key = info.get("writer_key")
    if not isinstance(key, str) or not re.fullmatch(r"w_[A-Za-z0-9_-]{43}", key):
        raise CollectorError("Cloud did not return a writer key")
    config = dict(writer_key=key, codex=codex)
    if claude:
        config["claude"] = claude
    atomic_json(CONFIG, config)


def delete_cloud_data():
    if not CONFIG.exists():
        return
    config = read_json(CONFIG)
    if cloud("DELETE", "cloud/account", config["writer_key"]) is not None:
        raise CollectorError("Cloud did not confirm deletion")
    CONFIG.unlink()


def run(config, codex_home=None, claude_dir=None):
    failures = 0
    for provider in ("codex", "claude"):
        try:
            if provider == "codex":
                executable = config.get("codex")
                if not executable:
                    continue
                reading = read_codex(executable, codex_home)
            else:
                reading = claude_reading(claude_dir or Path.home() / ".claude", config.get("claude"))
                if not reading:
                    print("Claude: waiting for a weekly reading")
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
    init.add_argument("--claude")
    for name in ("run", "pair", "setup-claude", "check-codex", "check-claude"):
        sub.add_parser(name)
    sub.add_parser("delete-cloud-data", help="Delete this user's cloud readings and disconnect all paired iPhones")
    sub.add_parser("claude-status").add_argument("--aipacebar-managed", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    try:
        # Polling and pairing use the profile captured by init, including in an
        # interactive shell that happens to select a different Codex home.
        paths = service_paths(os.environ if args.command in {"init", "check-codex", "check-claude"} else {})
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
        if args.command == "check-claude":
            claude_live_reading(paths["CLAUDE_CONFIG_DIR"], shutil.which("claude"))
            print("Claude weekly limit available in the background")
            return 0
        STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
        with (STATE / "collector.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if args.command == "init":
                def find(name, argument):
                    executable = shutil.which(os.path.expanduser(argument) if argument else name)
                    if argument and not executable:
                        raise CollectorError(f"Specified {name} executable not found")
                    return os.path.abspath(executable) if executable else None

                setup(find("codex", args.codex), update_codex=args.codex is not None,
                      claude=find("claude", args.claude), update_claude=args.claude is not None)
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
            return run(config, paths["CODEX_HOME"], paths["CLAUDE_CONFIG_DIR"])
    except (OSError, CollectorError, ValueError, KeyError, TypeError) as issue:
        reason = str(issue) if isinstance(issue, CollectorError) else "could not load or save collector data"
        print(reason, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
