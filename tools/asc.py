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
  shots [--dir DIR] [--version V] [--locale L] [--dry-run]
                            upload the PNGs in DIR (default docs/store/shots) as the version's
                            screenshots: a name starting 69-/67-/65-/61-/ipad- picks the display
                            type, and the files go up in name order
  review [--file F] [--version V] [--dry-run]
                            put the markdown in F (default docs/store/review-notes.md) into App Review
                            Information as plain text; the field is limited to 4000 characters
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

# What a screenshot file name starts with, and the App Store Connect display type it belongs to.
# There is no APP_IPHONE_69: the 6.9" listing slot is the APP_IPHONE_67 bucket, which takes 1320×2868 (or 1290×2796).
DISPLAY_TYPES = [
    ("69-", "APP_IPHONE_67"),
    ("67-", "APP_IPHONE_67"),
    ("65-", "APP_IPHONE_65"),
    ("61-", "APP_IPHONE_61"),
    ("ipad-", "APP_IPAD_PRO_3GEN_129"),
]
# A version can only take screenshots while it is still being edited.
EDITABLE = ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED")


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

    def request(self, method, path, body=None):
        """One call that may change something. Returns the decoded body ({} when there is none)."""
        data = None if body is None else json.dumps(body).encode()
        headers = {"Authorization": "Bearer " + self.bearer}
        if data:
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(API + path, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            die(f"{method} {path} -> {e.code}\n{e.read().decode(errors='replace')[:900]}")
        except urllib.error.URLError as e:
            die(f"{method} {path} failed: {e.reason}")

    def delete(self, path):
        req = urllib.request.Request(API + path, headers={"Authorization": "Bearer " + self.bearer}, method="DELETE")
        try:
            with urllib.request.urlopen(req, timeout=60):
                return
        except urllib.error.HTTPError as e:
            die(f"DELETE {path} -> {e.code}\n{e.read().decode(errors='replace')[:600]}")
        except urllib.error.URLError as e:
            die(f"DELETE {path} failed: {e.reason}")

    def put(self, operation, path):
        """One uploadOperation the API handed back: a byte range of the file, its own headers, its own URL."""
        offset = int(operation.get("offset", 0))
        with open(path, "rb") as f:
            f.seek(offset)
            chunk = f.read(int(operation["length"]))
        headers = {h["name"]: h["value"] for h in operation.get("requestHeaders", [])}
        req = urllib.request.Request(operation["url"], data=chunk, headers=headers,
                                     method=operation.get("method", "PUT"))
        try:
            with urllib.request.urlopen(req, timeout=300):
                return
        except urllib.error.HTTPError as e:
            die(f"upload {os.path.basename(path)} @{offset} -> {e.code}\n{e.read().decode(errors='replace')[:600]}")
        except urllib.error.URLError as e:
            die(f"upload {os.path.basename(path)} @{offset} failed: {e.reason}")

    def wait_asset(self, path, timeout=180):
        """App Store Connect checks the picture after the bytes are in; only COMPLETE means it is on the listing."""
        deadline = time.time() + timeout
        state = "?"
        while time.time() < deadline:
            state = (self.get(path)["data"]["attributes"].get("assetDeliveryState") or {}).get("state", "?")
            if state == "COMPLETE":
                return state
            if state == "FAILED":
                die(f"asset processing failed: {self.get(path)['data']['attributes'].get('assetDeliveryState')}")
            time.sleep(3)
        return f"{state} (still processing after {timeout}s)"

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


def groups(directory):
    """The PNGs in `directory`, grouped by display type, each group in file-name order."""
    out, from_prefix = {}, {}
    for name in sorted(os.listdir(directory)):
        if not name.lower().endswith(".png"):
            continue
        for prefix, kind in DISPLAY_TYPES:
            if name.startswith(prefix):
                # 69- and 67- are the same slot on App Store Connect; two of them would overwrite each other
                if from_prefix.setdefault(kind, prefix) != prefix:
                    die(f"{name}: {from_prefix[kind]} and {prefix} are the same App Store slot — keep one set")
                out.setdefault(kind, []).append(os.path.join(directory, name))
                break
        else:
            die(f"{name}: the name does not start with 69-, 67-, 65-, 61- or ipad-, so its display type is unknown")
    return out


def shots(c, rest):
    """Put the screenshots in a folder on the editable App Store version, replacing what is there."""
    directory, want_version, locale, dry = "docs/store/shots", None, "en-US", False
    for flag, key in (("--dir", "dir"), ("--version", "version"), ("--locale", "locale")):
        if flag in rest:
            i = rest.index(flag)
            if i + 1 >= len(rest):
                die(f"{flag} needs a value")
            if key == "dir":
                directory = rest[i + 1]
            elif key == "version":
                want_version = rest[i + 1]
            else:
                locale = rest[i + 1]
    dry = "--dry-run" in rest

    if not os.path.isdir(directory):
        die(f"no such folder: {directory}")
    by_kind = groups(directory)
    if not by_kind:
        die(f"no PNGs in {directory}")

    app_id = c.app["id"]
    versions = c.get(f"/v1/apps/{app_id}/appStoreVersions?filter%5Bplatform%5D=IOS&limit=10"
                     "&fields%5BappStoreVersions%5D=versionString,appStoreState,platform")["data"]
    if want_version:
        versions = [v for v in versions if v["attributes"]["versionString"] == want_version]
        if not versions:
            die(f"no iOS version {want_version} on App Store Connect")
    editable = [v for v in versions if v["attributes"].get("appStoreState") in EDITABLE]
    version = (editable or versions)[0]
    state = version["attributes"].get("appStoreState")
    if state not in EDITABLE:
        die(f"version {version['attributes']['versionString']} is {state} — screenshots can only go on a version "
            "that is still being edited (PREPARE_FOR_SUBMISSION)")

    locs = c.get(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50"
                 "&fields%5BappStoreVersionLocalizations%5D=locale")["data"]
    loc = next((l for l in locs if l["attributes"]["locale"] == locale), None)
    if not loc:
        die(f"version {version['attributes']['versionString']} has no {locale} localization "
            f"(has: {', '.join(l['attributes']['locale'] for l in locs)})")

    print(f"version {version['attributes']['versionString']} ({state})  locale {loc['attributes']['locale']}")
    existing = c.get(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?limit=50"
                     "&fields%5BappScreenshotSets%5D=screenshotDisplayType")["data"]
    for kind, files in by_kind.items():
        print(f"\n{kind}  ({len(files)} file(s))")
        for f in files:
            print(f"    {os.path.basename(f):<22} {os.path.getsize(f) / 1024:>8.0f} KB")
        if dry:
            continue
        old = next((s for s in existing if s["attributes"]["screenshotDisplayType"] == kind), None)
        if old:
            c.delete(f"/v1/appScreenshotSets/{old['id']}")
            print("    replaced the set that was there")
        set_id = c.request("POST", "/v1/appScreenshotSets", {
            "data": {"type": "appScreenshotSets",
                     "attributes": {"screenshotDisplayType": kind},
                     "relationships": {"appStoreVersionLocalization": {
                         "data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]["id"]
        for f in files:
            shot = c.request("POST", "/v1/appScreenshots", {
                "data": {"type": "appScreenshots",
                         "attributes": {"fileSize": os.path.getsize(f), "fileName": os.path.basename(f)},
                         "relationships": {"appScreenshotSet": {
                             "data": {"type": "appScreenshotSets", "id": set_id}}}}})["data"]
            for op in shot["attributes"].get("uploadOperations") or []:
                c.put(op, f)
            c.request("PATCH", f"/v1/appScreenshots/{shot['id']}",
                      {"data": {"type": "appScreenshots", "id": shot["id"], "attributes": {"uploaded": True}}})
            state_ = c.wait_asset(f"/v1/appScreenshots/{shot['id']}?fields%5BappScreenshots%5D=assetDeliveryState")
            print(f"    {os.path.basename(f):<22} {state_}")
    if dry:
        print("\ndry run — nothing was uploaded")
    return 0


def plain_notes(md):
    """Markdown in, the plain text App Review reads out.

    Headings lose their hashes, emphasis its stars, and a paragraph that was hard-wrapped in the file
    becomes one long line — the field in App Store Connect wraps by itself, and a stray newline in the
    middle of a sentence there reads like a mistake.
    """
    blocks, current = [], []
    def flush():
        if current:
            blocks.append(" ".join(current))
            current.clear()
    for line in md.splitlines():
        s = line.strip()
        if not s:
            flush()
            continue
        if s.startswith("# "):
            continue                      # the document's own title: the field has its own label
        if s.startswith("## "):
            flush()
            blocks.append(s[3:].strip())
            continue
        s = s.replace("**", "").replace("`", "")
        if s[0].isdigit() or s.startswith("- "):
            flush()                       # every list item stands on its own
        current.append(s)
    flush()
    return "\n\n".join(blocks)


def review(c, rest):
    """Put a markdown file into App Review Information, as the plain text that field expects."""
    path, want_version, dry = "docs/store/review-notes.md", None, False
    for flag, key in (("--file", "file"), ("--version", "version")):
        if flag in rest:
            i = rest.index(flag)
            if i + 1 >= len(rest):
                die(f"{flag} needs a value")
            if key == "file":
                path = rest[i + 1]
            else:
                want_version = rest[i + 1]
    dry = "--dry-run" in rest

    if not os.path.isfile(path):
        die(f"no such file: {path}")
    notes = plain_notes(open(path, encoding="utf-8").read())
    if len(notes) > 4000:
        die(f"{path} is {len(notes)} characters as plain text; App Review Information takes 4000")

    app_id = c.app["id"]
    versions = c.get(f"/v1/apps/{app_id}/appStoreVersions?filter%5Bplatform%5D=IOS&limit=10"
                     "&fields%5BappStoreVersions%5D=versionString,appStoreState")["data"]
    if want_version:
        versions = [v for v in versions if v["attributes"]["versionString"] == want_version]
        if not versions:
            die(f"no iOS version {want_version} on App Store Connect")
    version = (versions or [None])[0]
    if not version:
        die("this app has no iOS version on App Store Connect")
    v = version["attributes"]
    detail = c.get(f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail"
                   "?fields%5BappStoreReviewDetails%5D=notes,contactEmail")["data"]
    if not detail:
        die(f"version {v['versionString']} has no App Review Information record; the field cannot be created by the API")

    old = detail["attributes"].get("notes") or ""
    print(f"version {v['versionString']} ({v.get('appStoreState')})  contact {detail['attributes'].get('contactEmail')}")
    print(f"notes: {len(old)} -> {len(notes)} characters")
    print("----")
    print(notes)
    print("----")
    if dry:
        print("dry run — nothing was written")
        return 0
    if old == notes:
        print("already identical — nothing to write")
        return 0
    c.request("PATCH", f"/v1/appStoreReviewDetails/{detail['id']}",
              {"data": {"type": "appStoreReviewDetails", "id": detail["id"], "attributes": {"notes": notes}}})
    back = c.get(f"/v1/appStoreReviewDetails/{detail['id']}?fields%5BappStoreReviewDetails%5D=notes")["data"]
    same = (back["attributes"].get("notes") or "") == notes
    print(f"written; read back {'identical' if same else 'DIFFERENT'}")
    return 0 if same else 2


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

    if cmd == "shots":
        return shots(c, rest)

    if cmd == "review":
        return review(c, rest)

    die(f"unknown command {cmd!r}")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
