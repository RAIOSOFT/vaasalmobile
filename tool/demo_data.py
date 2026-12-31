#!/usr/bin/env python3
"""Adds the demo people, properties, shops and posts to a real Firebase project, and takes them out again.

    python3 tool/demo_data.py add staging --email demo@example.com --tenant-email tenant@example.com
    python3 tool/demo_data.py remove staging

The content is the same as the local demo: it is read from tool/seed_emulator.py. Dates count from today,
so run "add" again on the day of a demo to refresh them.

"add" never replaces something it did not put there itself, and it keeps a list of what it added in the
project, at vaasal-demo-manifest/seed. "remove" deletes what is on that list and nothing else. Things made
by hand in the app with the demo login are not on the list and stay.
"""
import argparse
import base64
import getpass
import io
import json
import os
import re
import runpy
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PREFIX = "vaasal-demo-"
MANIFEST = "vaasal-demo-manifest/seed"
OWNER, TENANT = PREFIX + "owner", PREFIX + "tenant"
USERNAMES = {"owner": "meera_demo", "tenant": "ravi_demo"}
SHARED = {"vaasal-categories", "vaasal-admin-config"}  # Used by everyone: added only where missing, never replaced.


def local_demo():
    """Runs the local seed with its network calls caught, and returns what it would have written."""
    documents, files = {}, {}

    def catch(request):
        url = urllib.parse.unquote(request.full_url)
        if "accounts:signUp" in url:
            handle = json.loads(request.data)["email"].split("@")[0]
            answer = {"localId": PREFIX + handle}
        elif "/documents/" in url:
            path, _, query = url.split("/documents/")[1].partition("?")
            fields = json.loads(request.data)["fields"]
            documents[path] = {**documents.get(path, {}), **fields} if query else fields
            answer = {}
        elif "/o?name=" in url:
            files[url.split("/o?name=")[1]] = request.data
            answer = {"downloadTokens": "local"}
        else:
            raise SystemExit(f"tool/seed_emulator.py made a call this script does not know: {url}")
        return io.BytesIO(json.dumps(answer).encode())

    real, urllib.request.urlopen = urllib.request.urlopen, catch
    try:
        out, sys.stdout = sys.stdout, io.StringIO()
        try:
            runpy.run_path(str(ROOT / "tool/seed_emulator.py"))
        finally:
            sys.stdout = out
    finally:
        urllib.request.urlopen = real
    if not documents or not files:
        sys.exit("No pictures found. The web app must be next to this folder, at ../gbot.")
    return documents, files


def for_project(documents, emails):
    """Gives everything a vaasal-demo- id, so nothing can clash with real data, and fills in the real logins."""
    ids = {}
    for path in documents:
        collection, first = path.split("/")[:2]
        if collection not in SHARED | {"vaasal-usernames", "vaasal-posts-likes"} and "@" not in first:
            ids[first] = first if first.startswith(PREFIX) else PREFIX + first

    def text(s):
        for old, new in emails.items():
            s = s.replace(old, new)
        return s

    def walk(key, v):
        if "mapValue" in v:
            return {"mapValue": {"fields": {text(k): walk(k, x) for k, x in v["mapValue"].get("fields", {}).items()}}}
        if "arrayValue" in v:
            return {"arrayValue": {"values": [walk(key, x) for x in v["arrayValue"].get("values", [])]}}
        if "stringValue" not in v:
            return v
        s = v["stringValue"]
        if key.lower().endswith("username"):
            s = USERNAMES.get(s, s)
        elif key.lower().endswith("id"):
            s = ids.get(s, s)
        return {"stringValue": text(s)}

    def place(path):
        parts = path.split("/")
        if parts[0] == "vaasal-usernames":
            parts[1] = USERNAMES[parts[1]]
        elif parts[0] == "vaasal-posts-likes":
            post, who = parts[1].split("_", 1)
            parts[1] = f"{ids[post]}_{who}"
        elif parts[0] not in SHARED:
            parts = [parts[0]] + [ids.get(p, p) for p in parts[1:]]
        return text("/".join(parts))

    return {place(path): {k: walk(k, v) for k, v in fields.items()} for path, fields in documents.items()}


class Project:
    def __init__(self, target):
        env = json.loads((ROOT / f"env/{'production' if target == 'live' else target}.json").read_text())
        self.id, self.bucket = env["FIREBASE_PROJECT_ID"], env["FIREBASE_STORAGE_BUCKET"]
        if target == "emulator":
            host = lambda name, port: "http://" + os.environ.get(name, f"localhost:{port}")
            firestore, storage = host("FIRESTORE_EMULATOR_HOST", 8080), host("FIREBASE_STORAGE_EMULATOR_HOST", 9199)
            auth, self.token = host("FIREBASE_AUTH_EMULATOR_HOST", 9099) + "/identitytoolkit.googleapis.com", "owner"
        else:
            firestore, storage = "https://firestore.googleapis.com", "https://firebasestorage.googleapis.com"
            auth, self.token = "https://identitytoolkit.googleapis.com", access_token()
        self.documents = f"{firestore}/v1/projects/{self.id}/databases/{env.get('FIRESTORE_DATABASE_ID', '(default)')}/documents"
        self.accounts = f"{auth}/v1/projects/{self.id}/accounts"
        self.files = f"{storage}/v0/b/{self.bucket}/o"

    def call(self, url, body=None, method="POST", kind="application/json", signed=True):
        data = body if body is None or isinstance(body, bytes) else json.dumps(body).encode()
        headers = {"Content-Type": kind}
        if signed:
            headers |= {"Authorization": f"Bearer {self.token}", "x-goog-user-project": self.id}
        with urllib.request.urlopen(urllib.request.Request(url, data, headers, method=method), timeout=60) as response:
            return json.loads(response.read() or b"{}")

    def document(self, path):
        return f"{self.documents}/{urllib.parse.quote(path)}"

    def existing(self, paths):
        root = self.documents.split("/v1/")[1]
        found = self.call(f"{self.documents}:batchGet", {"documents": [f"{root}/{p}" for p in paths], "mask": {"fieldPaths": ["__name__"]}})
        return {d["found"]["name"].split("/documents/")[1] for d in found if "found" in d}

    def manifest(self):
        try:
            fields = self.call(self.document(MANIFEST), method="GET").get("fields", {})
        except urllib.error.HTTPError as e:
            if e.code != 404: raise
            fields = {}
        return {k: {v["stringValue"] for v in fields.get(k, {}).get("arrayValue", {}).get("values", [])}
                for k in ("documents", "files", "accounts")}

    def save_manifest(self, manifest):
        self.call(self.document(MANIFEST), {"fields": {k: {"arrayValue": {"values": [{"stringValue": s} for s in sorted(v)]}}
                                                       for k, v in manifest.items()}}, "PATCH")

    def rules_are_current(self):
        """The web app's rules let anyone read shops, so a refusal means older rules are in place."""
        try:
            self.call(f"{self.documents}/vaasal-mpusers?pageSize=1&mask.fieldPaths=verified", method="GET", signed=False)
            return True
        except urllib.error.HTTPError as e:
            if e.code != 403: raise
            return False


def access_token():
    """The Google account the Firebase tool on this computer is signed in with. No key file."""
    script = """
        const lib = require('path').dirname(require('fs').realpathSync(process.argv[1])) + '/../';
        const auth = require(lib + 'auth'), options = {};
        auth.setActiveAccount(options, auth.getGlobalDefaultAccount());
        require(lib + 'requireAuth').requireAuth(options).then(() => require(lib + 'apiv2').getAccessToken())
          .then(token => process.stdout.write('TOKEN ' + token), () => process.exit(1));"""
    firebase = shutil.which("firebase") or sys.exit("The Firebase tool is not installed. Install it with: npm install -g firebase-tools")
    done = subprocess.run(["node", "-e", script, firebase], capture_output=True, text=True)
    if done.returncode or "TOKEN " not in done.stdout:
        sys.exit("Sign in first with: firebase login")
    return done.stdout.split("TOKEN ")[1].strip()


def everywhere(action, items):
    with ThreadPoolExecutor(8) as pool:
        return list(pool.map(action, items))


def new_password():
    if not sys.stdin.isatty():
        return sys.stdin.readline().rstrip("\n")
    while True:
        password = getpass.getpass("Choose a password for the demo login (nothing shows while you type): ")
        if len(password) < 8: print("Use at least 8 characters.")
        elif password == getpass.getpass("Type it again: "): return password
        else: print("Those did not match.")


def add(project, args):
    emails = {"owner@example.test": args.email.lower(), "tenant@example.test": args.tenant_email.lower()}
    documents, files = local_demo()
    if args.target == "live":  # Would hand out tokens to every customer.
        documents = {p: f for p, f in documents.items() if not p.startswith("vaasal-admin-config/")}
    documents = for_project(documents, emails)
    documents[f"vaasal-users/{OWNER}"]["phoneNumber"] = {"stringValue": args.phone}
    documents[f"vaasal-users/{OWNER}"]["phoneVerified"] = {"booleanValue": bool(args.phone)}

    # Checks everything before changing anything.
    manifest = project.manifest()
    taken = project.existing(documents) - manifest["documents"]
    documents = {p: f for p, f in documents.items() if not (p in taken and p.split("/")[0] in SHARED)}
    if clash := sorted(taken & documents.keys()):
        sys.exit("Stopped, nothing was changed. These already exist and were not added by this script:\n  " + "\n  ".join(clash))

    people = {OWNER: ("Meera Nair", args.email.lower(), args.phone), TENANT: ("Ravi Kumar", args.tenant_email.lower(), "")}
    there = {u["localId"] for u in project.call(f"{project.accounts}:lookup", {"localId": list(people)}).get("users", [])}
    password = new_password() if args.new_password or there != set(people) else None
    folder = f"vaasal-properties/{OWNER}/{PREFIX}lake"
    names = {name: f"{folder}/{name}" for name in files}
    # Saved first, so a run that breaks off half-way can still be removed.
    project.save_manifest({"documents": manifest["documents"] | documents.keys(), "files": manifest["files"] | set(names.values()),
                           "accounts": manifest["accounts"] | people.keys()})
    for uid, (name, email, phone) in people.items():
        body = {"localId": uid, "displayName": name, "email": email, "emailVerified": True,
                **({"phoneNumber": phone} if phone else {}), **({"password": password} if password else {})}
        try:
            project.call(f"{project.accounts}:update" if uid in there else project.accounts, body)
        except urllib.error.HTTPError as e:
            reason = json.load(e)["error"]["message"]
            sys.exit(f"The login {email} could not be made ({reason}). Choose another email or phone, or run remove.")

    links = {}
    for name, picture in files.items():
        stored = project.call(f"{project.files}?name={urllib.parse.quote(names[name], safe='')}", picture, kind="image/jpeg")
        links[name] = f"{project.files}/{urllib.parse.quote(names[name], safe='')}?alt=media&token={stored['downloadTokens'].split(',')[0]}"

    def write(item):
        path, fields = item
        body = re.sub(r'"http://localhost:9199/[^"]*/o/([^"?]+)\?[^"]*"', lambda m: json.dumps(links[m[1]]), json.dumps({"fields": fields}))
        project.call(project.document(path), body.encode(), "PATCH")
    everywhere(write, documents.items())
    print(f"Added {len(documents)} records, {len(files)} photo and {len(people)} logins to {project.id}.")
    print(f"Sign in as {args.email.lower()}" + (f" or {args.phone}" if args.phone else "") + f". The tenant is {args.tenant_email.lower()}, same password.")
    if not project.rules_are_current():
        print("\nThe security rules in this project are older than the web app's, so the app cannot read this data yet.")


def remove(project, args):
    manifest = project.manifest()
    if not any(manifest.values()):
        return print(f"There is no demo data from this script in {project.id}.")

    def gone(url):
        try:
            project.call(url, method="DELETE")
        except urllib.error.HTTPError as e:
            if e.code != 404: raise
    everywhere(lambda p: gone(project.document(p)), manifest["documents"])
    everywhere(lambda f: gone(f"{project.files}/{urllib.parse.quote(f, safe='')}"), manifest["files"])
    left = project.call(f"{project.accounts}:lookup", {"localId": sorted(manifest["accounts"])}).get("users", [])
    for user in left:
        project.call(f"{project.accounts}:delete", {"localId": user["localId"]})
    gone(project.document(MANIFEST))
    print(f"Removed {len(manifest['documents'])} records, {len(manifest['files'])} photo and {len(left)} logins from {project.id}.")


def main():
    saved = ROOT / "private/demo-tenant-email.txt"
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["add", "remove"])
    parser.add_argument("target", choices=["staging", "live", "emulator"])
    parser.add_argument("--email", help="email of the demo login")
    parser.add_argument("--tenant-email", default=saved.read_text().strip() if saved.exists() else None,
                        help="email of the second login, the tenant (kept in private/demo-tenant-email.txt)")
    parser.add_argument("--phone", default="", help="test phone number of the demo login, such as +919999900000")
    parser.add_argument("--new-password", action="store_true", help="change the password of logins that already exist")
    args = parser.parse_args()
    if args.action == "add" and not args.email:
        parser.error("add needs --email")
    if args.action == "add" and not args.tenant_email:
        parser.error("add needs --tenant-email, or the file private/demo-tenant-email.txt")
    if args.phone and not re.fullmatch(r"\+91[6-9]\d{9}", args.phone):
        parser.error("--phone must look like +919999900000")
    if args.target == "live" and input("This changes the LIVE project that customers use. Type its id, vaasalai, to go on: ") != "vaasalai":
        sys.exit("Stopped. Nothing was changed.")
    project = Project(args.target)
    try:
        (add if args.action == "add" else remove)(project, args)
    except urllib.error.HTTPError as e:
        sys.exit(f"{project.id} refused a request ({e.code}). {e.read().decode()[:300]}")


if __name__ == "__main__":
    main()
