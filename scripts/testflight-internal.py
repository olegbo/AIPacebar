#!/usr/bin/env python3
"""Verify or assign AIPacebar iPhone builds to its existing internal TestFlight group."""

import argparse
import os
from pathlib import Path
import sys
import time
from urllib.parse import urlsplit

import httpx
import jwt


APP = "6843359513"
GROUP_ID = "c1b4b777-2fd7-4df8-b775-312f6d41cefc"
GROUP = f"/betaGroups/{GROUP_ID}"
GROUP_NAME = "AIPacebar Internal Auto"
HOST = "api.appstoreconnect.apple.com"


def fail(message):
    raise SystemExit(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    selection = parser.add_mutually_exclusive_group(required=True)
    selection.add_argument("--build", help="CFBundleVersion from the uploaded iPhone archive")
    selection.add_argument("--all-active", action="store_true", help="Include all valid, unexpired iPhone builds")
    parser.add_argument("--version", help="Marketing version (required with --build)")
    parser.add_argument("--apply", action="store_true", help="Assign missing builds; default only checks")
    parser.add_argument("--wait-seconds", type=int, default=0, help="Wait for a newly uploaded build to become valid")
    args = parser.parse_args()
    if args.build and not args.version:
        parser.error("--build requires --version")
    if args.wait_seconds < 0 or (args.wait_seconds and not args.build):
        parser.error("--wait-seconds requires --build and must be non-negative")

    try:
        key_path = Path(os.environ["ASC_KEY_PATH"]).expanduser()
        key_id = os.environ["ASC_KEY_ID"]
        issuer = os.environ["ASC_ISSUER_ID"]
    except KeyError as error:
        fail(f"Set {error.args[0]} for the AIPacebar App Store Connect API key")

    signing_key = key_path.read_bytes()
    with httpx.Client(base_url=f"https://{HOST}/v1", timeout=15) as client:
        def api(method, path, **kwargs):
            parsed = urlsplit(path)
            if parsed.netloc and (parsed.scheme != "https" or parsed.netloc != HOST):
                fail("Unexpected App Store Connect pagination URL")
            now = int(time.time())
            token = jwt.encode({"iss": issuer, "iat": now, "exp": now + 120, "aud": "appstoreconnect-v1"},
                               signing_key, algorithm="ES256", headers={"kid": key_id})
            reply = client.request(method, path, headers={"Authorization": f"Bearer {token}"}, **kwargs)
            if reply.status_code not in (200, 204):
                try:
                    codes = ", ".join(e.get("code", "UNKNOWN") for e in reply.json().get("errors", []))
                except ValueError:
                    codes = ""
                fail(f"App Store Connect returned HTTP {reply.status_code} {codes}".rstrip())
            return reply.json() if reply.content else None

        def pages(path, **params):
            result = api("GET", path, params=params)
            while True:
                yield result
                next_page = result.get("links", {}).get("next")
                if not next_page:
                    return
                result = api("GET", next_page)

        group = api("GET", GROUP)["data"]["attributes"]
        app = api("GET", f"{GROUP}/app")["data"]
        if group["name"] != GROUP_NAME or not group["isInternalGroup"] or app["id"] != APP:
            fail("Refusing to change anything: wrong AIPacebar app or internal group")

        query = {"filter[app]": APP, "limit": 100, "include": "preReleaseVersion"}
        if args.build:
            query.update({"filter[version]": args.build, "filter[preReleaseVersion.version]": args.version})

        def candidates():
            for page in pages("/builds", **query):
                versions = {item["id"]: item["attributes"] for item in page.get("included", [])
                            if item["type"] == "preReleaseVersions"}
                for item in page["data"]:
                    a = item["attributes"]
                    if a["processingState"] != "VALID" or a.get("expired", False):
                        continue
                    version = versions[item["relationships"]["preReleaseVersion"]["data"]["id"]]
                    if version["platform"] != "IOS":
                        continue
                    if args.build and (version["version"] != args.version or a["version"] != args.build):
                        continue
                    yield item["id"], f'{version["version"]} ({a["version"]})'

        deadline = time.monotonic() + args.wait_seconds
        selected = dict(candidates())
        while args.build and not selected and time.monotonic() < deadline:
            time.sleep(min(10, max(0, deadline - time.monotonic())))
            selected = dict(candidates())
        if args.build and len(selected) != 1:
            fail(f"iPhone build {args.version} ({args.build}) is not uniquely available and valid")

        def assigned():
            return {item["id"] for page in pages(GROUP + "/builds", limit=100) for item in page["data"]}

        before = assigned()
        missing = selected.keys() - before
        if args.apply and missing and group["hasAccessToAllBuilds"]:
            # Allow Apple's automatic distribution to settle before trying manual assignment.
            for _ in range(3):
                time.sleep(2)
                before = assigned()
                missing = selected.keys() - before
                if not missing:
                    break
        if args.apply and missing:
            api("POST", GROUP + "/relationships/builds",
                json={"data": [{"type": "builds", "id": identifier} for identifier in sorted(missing)]})
            print(f"Assigned {len(missing)} build(s) manually")
        final = assigned() if args.apply and missing else before
        for identifier, label in selected.items():
            print(f"{label}: {('in ' + GROUP_NAME) if identifier in final else 'missing'}")
        if selected.keys() - final:
            fail("At least one selected build is not assigned")


if __name__ == "__main__":
    main()
