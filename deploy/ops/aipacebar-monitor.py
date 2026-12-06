#!/usr/bin/env python3
"""Watch the public API from an independent host and report transitions."""
import argparse
import json
import os
from pathlib import Path
import tempfile
from urllib.parse import urlencode
from urllib.request import Request, urlopen

URL = "https://aipacebar.olegb.dev/healthz"
HOME = Path.home()
TOKEN = HOME / ".claude/.ever_bot"
STATE = HOME / "Library/Application Support/AIPacebar/health-monitor.json"
CHAT = "970088"


def notify(message):
    key = TOKEN.read_text().strip()
    request = Request("https://api.telegram.org/bot" + key + "/sendMessage",
                      data=urlencode({"chat_id": CHAT, "text": message}).encode())
    try:
        with urlopen(request, timeout=15) as response:
            if not json.load(response).get("ok"):
                raise RuntimeError("Telegram did not accept the message")
    except Exception:
        # Do not log the request URL: it contains the bot token.
        raise RuntimeError("AIPacebar alert delivery failed") from None


def healthy():
    try:
        with urlopen(URL, timeout=10) as response:
            value = json.load(response)
        return value.get("status") == "ok" and value.get("mode") == "cloud" and value.get("apns") is True
    except (OSError, ValueError):
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test-alert", action="store_true")
    args = parser.parse_args()
    if args.test_alert:
        notify("AIPacebar: тест оповещений о сбоях API. Прод работает, действий не требуется.")
        print("Test alert delivered")
        return

    try:
        old = json.loads(STATE.read_text())
    except FileNotFoundError:
        old = {"failures": 0, "reported_down": False}
    ok = healthy()
    failures = 0 if ok else min(old["failures"] + 1, 2)
    down = old["reported_down"]
    if failures == 2 and not down:
        notify("AIPacebar: продовый API не прошёл две проверки подряд. https://aipacebar.olegb.dev/healthz")
        down = True
    elif ok and down:
        notify("AIPacebar: продовый API снова отвечает.")
        down = False

    STATE.parent.mkdir(parents=True, exist_ok=True)
    fd, temp = tempfile.mkstemp(prefix="health-", dir=STATE.parent)
    try:
        with os.fdopen(fd, "w") as handle:
            json.dump({"failures": failures, "reported_down": down}, handle)
        os.replace(temp, STATE)
    finally:
        Path(temp).unlink(missing_ok=True)


if __name__ == "__main__":
    main()
