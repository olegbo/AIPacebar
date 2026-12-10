import importlib.util
import json
from pathlib import Path
import shlex
import sys
import time

import pytest

spec = importlib.util.spec_from_file_location(
    "pace_collector", Path(__file__).resolve().parents[2] / "collector" / "pace-collector.py")
collector = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collector)


def test_codex_uses_base_weekly_bucket():
    now = time.time()
    weekly = {"windowDurationMins": 10080, "usedPercent": 27, "resetsAt": now + 300}
    short = {"windowDurationMins": 300, "usedPercent": 41, "resetsAt": now + 100}
    result = {"rateLimitsByLimitId": {"codex": {"primary": short, "secondary": weekly}},
              "rateLimits": {"primary": weekly | {"usedPercent": 52}}}
    assert collector.codex_sample(result, now) == collector.sample("codex", 27, now + 300, now)
    with pytest.raises(collector.CollectorError):
        collector.codex_sample({"rateLimits": {"primary": short}}, now)


@pytest.mark.parametrize("initialization_ok", [True, False])
def test_codex_waits_for_initialization_response(tmp_path, initialization_ok):
    child = tmp_path / "app-server.py"
    child.write_text("""
import json
import os
import select
import sys
import time

assert os.environ["CODEX_HOME"] == str(__import__("pathlib").Path(__file__).parent / "codex home")
pending = os.read(0, 65536).splitlines()
assert len(pending) == 1 and json.loads(pending[0])["method"] == "initialize"
assert not select.select([0], [], [], .1)[0], "sent a second message before initialize reply"
if sys.argv[1] == "False":
    print(json.dumps({"id": 1, "error": {"message": "initialization rejected"}}), flush=True)
else:
    print(json.dumps({"id": 1, "result": {}}), flush=True)
    assert json.loads(sys.stdin.readline())["method"] == "initialized"
    assert json.loads(sys.stdin.readline())["method"] == "account/rateLimits/read"
    print(json.dumps({"id": 2, "result": {"rateLimits": {"primary": {
        "windowDurationMins": 10080, "usedPercent": 27, "resetsAt": time.time() + 300,
    }}}}), flush=True)
""")
    executable = tmp_path / "codex"
    executable.write_text("#!/bin/sh\nexec " + shlex.join([sys.executable, str(child), str(initialization_ok)]) + "\n")
    executable.chmod(0o700)
    if initialization_ok:
        assert collector.read_codex(str(executable), tmp_path / "codex home")["used_percent"] == 27
    else:
        with pytest.raises(collector.CollectorError, match="initialization failed"):
            collector.read_codex(str(executable), tmp_path / "codex home")


def test_claude_wrap_preserves_previous_setting(tmp_path, monkeypatch):
    monkeypatch.setattr(collector, "STATE", tmp_path / "collector")
    settings = tmp_path / "claude" / "settings.json"
    monkeypatch.setattr(collector, "settings_path", lambda: settings)
    previous = {"type": "command", "command": "printf old", "padding": 3}
    collector.atomic_json(settings, {"statusLine": previous, "other": True})
    collector.setup_claude()
    first = json.loads(settings.read_bytes())
    assert first["statusLine"]["padding"] == 3 and first["other"] is True
    assert "claude-status" in first["statusLine"]["command"]
    collector.setup_claude()
    assert json.loads(settings.read_bytes()) == first
    assert json.loads((collector.STATE / "claude-statusline-original.json").read_bytes()) == previous


def test_claude_retains_timestamp_when_codex_fails(tmp_path, monkeypatch):
    snapshot = tmp_path / "claude.json"
    monkeypatch.setattr(collector, "SNAPSHOT", snapshot)
    monkeypatch.setattr(collector, "CLAUDE_POLL", tmp_path / "poll.json")
    now = time.time()
    week = {"used_percentage": 37, "resets_at": now + 300}
    reading = collector.claude_sample({"rate_limits": {"seven_day": week}}, now - 60)
    collector.atomic_json(snapshot, reading)
    assert snapshot.stat().st_mode & 0o777 == 0o600
    calls = []

    def publish(method, endpoint, key, body):
        calls.append((method, endpoint, key, body))
        return {"stored": True}

    def offline(_executable, _codex_home):
        raise collector.CollectorError("Codex unavailable")

    def usage_offline(*_args):
        raise collector.CollectorError("Claude usage API unavailable")

    monkeypatch.setattr(collector, "cloud", publish)
    monkeypatch.setattr(collector, "read_codex", offline)
    monkeypatch.setattr(collector, "claude_live_reading", usage_offline)
    assert collector.run({"writer_key": "test", "codex": "missing"}) == 1
    assert calls == [("PUT", "snapshot", "test", reading)]
    assert collector.claude_sample({"rate_limits": {}}, now) is None
    assert collector.claude_sample({"rate_limits": {"seven_day": week}}, now + 301) is None


def test_claude_polls_without_status_line_and_reuses_fresh_response(tmp_path, monkeypatch):
    monkeypatch.setattr(collector, "SNAPSHOT", tmp_path / "not-present.json")
    monkeypatch.setattr(collector, "CLAUDE_POLL", tmp_path / "poll.json")
    now = time.time()
    observed = collector.claude_api_sample({
        "limits": [{"kind": "weekly_all", "percent": 56, "percent_precise": 55.6,
                    "resets_at": collector.stamp(now + 1000)}],
        "seven_day": {"utilization": 60, "resets_at": collector.stamp(now + 1000)},
    }, now)
    assert observed["used_percent"] == 55.6
    calls = []

    def fetch(*args):
        calls.append(args)
        return observed

    monkeypatch.setattr(collector, "claude_live_reading", fetch)
    assert collector.claude_reading(tmp_path, None) == observed
    assert collector.claude_reading(tmp_path, None) == observed
    assert calls == [(tmp_path, None)]


def test_expired_claude_token_is_refetched_after_native_refresh(tmp_path, monkeypatch):
    credentials = tmp_path / ".credentials.json"
    def save(token, expires):
        collector.atomic_json(credentials, {"claudeAiOauth": {"accessToken": token, "expiresAt": expires}})

    save("expired", 1)
    calls = []
    def refresh(executable, directory):
        calls.append((executable, directory))
        save("renewed", time.time() * 1000 + 5000)

    monkeypatch.setattr(collector, "refresh_claude_login", refresh)
    monkeypatch.setattr(collector, "fetch_claude_usage", lambda token: token)
    assert collector.claude_live_reading(tmp_path, "/path/to/claude") == "renewed"
    assert calls == [("/path/to/claude", tmp_path)]


def test_two_user_homes_keep_independent_cloud_connections(tmp_path, monkeypatch):
    keys = iter(["w_" + "a" * 43, "w_" + "b" * 43])
    monkeypatch.setattr(collector, "cloud", lambda *_args: {"writer_key": next(keys)})
    configs = []
    for name in ("alice", "bob"):
        state = tmp_path / name / ".config" / "aipacebar"
        monkeypatch.setattr(collector, "CONFIG", state / "collector.json")
        collector.setup(f"/home/{name}/.local/bin/codex")
        collector.setup("ignored")
        configs.append(collector.read_json(collector.CONFIG))
        assert collector.CONFIG.stat().st_mode & 0o777 == 0o600
    assert configs[0]["writer_key"] != configs[1]["writer_key"]
    assert configs[0]["codex"] != configs[1]["codex"]


def test_setup_can_add_and_change_codex_without_new_cloud_account(tmp_path, monkeypatch):
    monkeypatch.setattr(collector, "CONFIG", tmp_path / "collector.json")
    key = "w_" + "a" * 43
    monkeypatch.setattr(collector, "cloud", lambda *_args: {"writer_key": key})
    collector.setup(None)

    def unexpected_enrollment(*_args):
        pytest.fail("Changing Codex must not create a new cloud account")

    monkeypatch.setattr(collector, "cloud", unexpected_enrollment)
    collector.setup("/usr/bin/codex")
    assert collector.read_json(collector.CONFIG) == {"writer_key": key, "codex": "/usr/bin/codex"}
    collector.setup("/opt/bin/codex", update_codex=True)
    collector.setup(None)
    assert collector.read_json(collector.CONFIG) == {"writer_key": key, "codex": "/opt/bin/codex"}


def test_timer_can_restore_profile_paths_without_shell_environment(tmp_path, monkeypatch):
    env_file = tmp_path / "default config" / "aipacebar" / "systemd.env"
    monkeypatch.setattr(collector, "SYSTEMD_ENV", env_file)
    custom = {
        "XDG_CONFIG_HOME": str(tmp_path / "config with spaces"),
        "CODEX_HOME": str(tmp_path / 'Profile "B"'),
    }
    paths = collector.service_paths(custom)
    collector.write_service_paths(paths)
    assert env_file.stat().st_mode & 0o777 == 0o600
    assert collector.service_paths({}) == paths
    for name in custom:
        assert paths[name] == Path(custom[name]).resolve()


def test_delete_cloud_data_removes_local_key_only_after_confirmation(tmp_path, monkeypatch):
    path = tmp_path / "collector.json"
    monkeypatch.setattr(collector, "CONFIG", path)
    collector.atomic_json(path, {"writer_key": "test-writer"})
    results = iter([collector.CollectorError("Cloud request failed"), {"unexpected": "body"}, None])
    requests = []

    def respond(*args):
        requests.append(args)
        result = next(results)
        if isinstance(result, Exception):
            raise result
        return result

    monkeypatch.setattr(collector, "cloud", respond)
    with pytest.raises(collector.CollectorError):
        collector.delete_cloud_data()
    assert path.exists()
    with pytest.raises(collector.CollectorError):
        collector.delete_cloud_data()
    assert path.exists()
    collector.delete_cloud_data()
    collector.delete_cloud_data()
    assert not path.exists()
    assert requests == [("DELETE", "cloud/account", "test-writer")] * 3


@pytest.mark.parametrize("marked", [False, True])
def test_relocated_statusline_does_not_wrap_itself(tmp_path, monkeypatch, marked):
    monkeypatch.setattr(collector, "STATE", tmp_path / "collector")
    settings = tmp_path / "claude" / "settings.json"
    monkeypatch.setattr(collector, "settings_path", lambda: settings)
    original = {"type": "command", "command": "printf original", "padding": 7}
    wrapper = {"type": "command", "command": "/old/python3 /old/aipacebar-collector claude-status", "padding": 7}
    if marked:
        wrapper["command"] += " --aipacebar-managed"
    collector.atomic_json(settings, {"statusLine": wrapper})
    collector.atomic_json(collector.STATE / "claude-statusline-original.json", original)
    # Recover even if an earlier installation accidentally saved the old wrapper as its delegate.
    collector.atomic_json(collector.STATE / "claude-statusline-current.json", wrapper)
    collector.setup_claude()
    updated = collector.read_json(settings)["statusLine"]
    assert updated["command"] != wrapper["command"]
    assert collector.managed_statusline(updated)
    assert updated["padding"] == 7
    assert collector.previous_statusline() == original
    assert collector.read_json(collector.STATE / "claude-statusline-current.json") == original
