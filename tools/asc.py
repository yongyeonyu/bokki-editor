#!/usr/bin/env python3
"""App Store Connect queries for BOKKI's release scripts — stdlib only, no pip install.

Signs an ES256 JWT itself (openssl for the signature, then DER -> raw r||s, which is
what JWT wants and what makes the difference between 200 and 401).

Credentials, in order of precedence:
  1. environment:  ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH
  2. ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8  and  ~/.appstoreconnect/issuer-id.txt

Commands:
  auth                      verify the credentials answer, print the app and team
  app                       print "<app_id> <bundle_id>"
  builds [--limit N]        recent builds, newest first
  latest                    print the highest build number on App Store Connect (0 if none)
  wait --version N          block until that build is VALID (or a terminal failure)
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "com.bokki.editor"
HOME_ASC = os.path.expanduser("~/.appstoreconnect")


def die(msg, code=1):
    print(f"asc: {msg}", file=sys.stderr)
    sys.exit(code)


def b64u(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def credentials():
    key_id = os.environ.get("ASC_KEY_ID")
    issuer = os.environ.get("ASC_ISSUER_ID")
    key_path = os.environ.get("ASC_KEY_PATH")

    if not key_id:
        # the only file in private_keys/ whose name matches AuthKey_<id>.p8
        d = os.path.join(HOME_ASC, "private_keys")
        if os.path.isdir(d):
            for name in sorted(os.listdir(d)):
                if name.startswith("AuthKey_") and name.endswith(".p8"):
                    key_id = name[len("AuthKey_"):-3]
                    break
    if not issuer:
        p = os.path.join(HOME_ASC, "issuer-id.txt")
        if os.path.isfile(p):
            issuer = open(p).read().strip()
    if not key_path and key_id:
        key_path = os.path.join(HOME_ASC, "private_keys", f"AuthKey_{key_id}.p8")

    missing = [n for n, v in (("ASC_KEY_ID", key_id), ("ASC_ISSUER_ID", issuer), ("key file", key_path)) if not v]
    if missing:
        die("missing " + ", ".join(missing) + " — set the environment or see App/README.md")
    if not os.path.isfile(key_path):
        die(f"key file not found: {key_path}")
    if not (len(issuer) == 36 and issuer.count("-") == 4):
        die(f"issuer id does not look like a UUID: {issuer!r} (the Key ID is not the issuer id)")
    return key_id, issuer, key_path


def der_to_raw(sig):
    """DER SEQUENCE{INTEGER r, INTEGER s} -> 64-byte r||s. JWT rejects DER."""
    if sig[0] != 0x30:
        die("signature is not a DER sequence")
    i = 2 if sig[1] < 0x80 else 2 + (sig[1] & 0x7F)
    rlen = sig[i + 1]
    r = sig[i + 2:i + 2 + rlen]
    j = i + 2 + rlen
    slen = sig[j + 1]
    s = sig[j + 2:j + 2 + slen]
    return r.lstrip(b"\x00").rjust(32, b"\x00") + s.lstrip(b"\x00").rjust(32, b"\x00")


def token(key_id, issuer, key_path):
    now = int(time.time())
    head = b64u(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}, separators=(",", ":")).encode())
    body = b64u(json.dumps({"iss": issuer, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
                           separators=(",", ":")).encode())
    signing_input = f"{head}.{body}".encode()
    with tempfile.TemporaryDirectory() as tmp:
        si = os.path.join(tmp, "si")
        out = os.path.join(tmp, "sig")
        open(si, "wb").write(signing_input)
        run = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path, "-out", out, si],
                             capture_output=True)
        if run.returncode != 0:
            die("openssl could not sign with the key: " + run.stderr.decode(errors="replace").strip())
        raw = der_to_raw(open(out, "rb").read())
    return f"{head}.{body}.{b64u(raw)}"


class Client:
    def __init__(self):
        self.key_id, self.issuer, self.key_path = credentials()
        self._token = None
        self._app = None

    @property
    def bearer(self):
        if not self._token:
            self._token = token(self.key_id, self.issuer, self.key_path)
        return self._token

    def get(self, path):
        req = urllib.request.Request(API + path, headers={"Authorization": "Bearer " + self.bearer})
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            body = e.read().decode(errors="replace")
            die(f"GET {path} -> {e.code}\n{body[:600]}")
        except urllib.error.URLError as e:
            die(f"GET {path} failed: {e.reason}")

    @property
    def app(self):
        if self._app is None:
            data = self.get(f"/v1/apps?filter%5BbundleId%5D={BUNDLE_ID}")
            if not data.get("data"):
                die(f"no app with bundle id {BUNDLE_ID} in this team")
            self._app = data["data"][0]
        return self._app

    def builds(self, limit=20):
        app_id = self.app["id"]
        data = self.get(f"/v1/builds?filter%5Bapp%5D={app_id}&limit={limit}&sort=-uploadedDate"
                        "&fields%5Bbuilds%5D=version,processingState,uploadedDate,expired")
        if "data" not in data:
            # some scoped keys cannot reach the bare collection; the app-scoped route has no filters
            data = self.get(f"/v1/apps/{app_id}/builds?limit={limit}")
        out = []
        for b in data.get("data", []):
            a = b.get("attributes", {})
            try:
                version = int(a.get("version", "0"))
            except ValueError:
                continue
            out.append({"id": b["id"], "version": version, "state": a.get("processingState", "?"),
                        "uploaded": a.get("uploadedDate", "")})
        return sorted(out, key=lambda x: x["version"], reverse=True)


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    cmd, rest = argv[0], argv[1:]
    c = Client()

    if cmd == "auth":
        app = c.app
        print(f"ok  team={c.issuer}  key={c.key_id}")
        print(f"app {app['attributes']['name']}  id={app['id']}  bundle={app['attributes']['bundleId']}")
        builds = c.builds(1)
        print("latest build on ASC: " + (str(builds[0]["version"]) if builds else "none"))
        return 0

    if cmd == "app":
        app = c.app
        print(f"{app['id']} {app['attributes']['bundleId']}")
        return 0

    if cmd == "builds":
        limit = 20
        if "--limit" in rest:
            limit = int(rest[rest.index("--limit") + 1])
        for b in c.builds(limit):
            print(f"{b['version']:>5}  {b['state']:<12} {b['uploaded']}")
        return 0

    if cmd == "latest":
        builds = c.builds(5)
        print(builds[0]["version"] if builds else 0)
        return 0

    if cmd == "wait":
        if "--version" not in rest:
            die("wait needs --version N")
        want = int(rest[rest.index("--version") + 1])
        timeout = 900
        if "--timeout" in rest:
            timeout = int(rest[rest.index("--timeout") + 1])
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            match = next((b for b in c.builds(10) if b["version"] == want), None)
            state = match["state"] if match else "NOT_SEEN_YET"
            if state != last:
                print(f"build {want}: {state}", flush=True)
                last = state
            if state in ("VALID", "INVALID", "FAILED"):
                return 0 if state == "VALID" else 2
            time.sleep(20)
        print(f"build {want}: still {last} after {timeout}s", flush=True)
        return 3

    die(f"unknown command {cmd!r}")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
