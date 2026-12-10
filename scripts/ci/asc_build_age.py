#!/usr/bin/env python3
"""Prints the age in days of the newest usable build of the app on App Store Connect (TestFlight: processed
and not expired), or -1 if there is none. Used by the periodic check of the TestFlight workflow (re-upload when
older than 70 days; TestFlight builds expire after 90).

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (the .p8 file), BUNDLE_ID.
Needs: pip install pyjwt cryptography. Never prints the key or the token.
"""
import datetime
import json
import os
import sys
import time
import urllib.parse
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com/v1"


def token() -> str:
    with open(os.environ["ASC_KEY_PATH"], "r", encoding="utf-8") as f:
        key = f.read()
    now = int(time.time())
    payload = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    return jwt.encode(payload, key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def get(path: str, params: dict, auth: str) -> dict:
    url = f"{API}/{path}?{urllib.parse.urlencode(params)}"
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {auth}"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def main() -> int:
    auth = token()
    apps = get("apps", {"filter[bundleId]": os.environ["BUNDLE_ID"], "limit": 1}, auth)["data"]
    if not apps:
        print("App not found on App Store Connect", file=sys.stderr)
        return 1
    # Builds that failed processing or were expired by hand do not count: the usable one could expire.
    builds = get("builds", {"filter[app]": apps[0]["id"], "filter[processingState]": "VALID", "filter[expired]": "false",
                            "sort": "-uploadedDate", "limit": 1}, auth)["data"]
    if not builds:
        print(-1)
        return 0
    uploaded = datetime.datetime.fromisoformat(builds[0]["attributes"]["uploadedDate"].replace("Z", "+00:00"))
    age = (datetime.datetime.now(datetime.timezone.utc) - uploaded).days
    print(age)
    return 0


if __name__ == "__main__":
    sys.exit(main())
