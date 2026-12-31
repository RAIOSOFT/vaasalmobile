#!/usr/bin/env python3
"""Copies Vaasal's old staging data into its own database and bucket, under the new names.

    python3 tool/copy_from_main.py            # preview: counts only, nothing is written
    python3 tool/copy_from_main.py --apply    # copy

From the project's main database:  tharaai-*  ->  vaasal-*,  admin-*  ->  vaasal-admin-*.  consult-jobs and
thaarai-mp* keep their names, because the web app still uses those. Record ids stay the same.
From the main bucket: the files those records link to, those in a Vaasal user's folder, and all tharaai-* folders.
Links in the copied records are changed to the copied files. Older links that only worked while the file was
public (storage.googleapis.com/bucket/file) become private links with a token, like the others.

The main database and bucket belong to other products too and are only read. A record or file that already
exists in Vaasal's database or bucket is left as it is, so the copy can be run again. The one exception is the
demo's stand-in categories and settings: the real ones replace them and leave the demo's list. In records copied
earlier, only links that still point at the main bucket are repaired.
"""
import argparse
import collections
import http.client
import json
import re
import sys
import threading
import urllib.parse
import uuid
from concurrent.futures import ThreadPoolExecutor

from demo_data import SHARED, Project

WANTED = re.compile(r"th+a+r+a+i|admin-|consult-jobs$")
LINK = re.compile(r"(https?://[^/\s\"']+/v0/b/|gs://)([a-z0-9._-]+)(/o/|/)([^?\s\"'<>)]+)(\?[^\s\"'<>)]*)?")

PUBLIC = re.compile(r"https?://storage\.googleapis\.com/([a-z0-9._-]+)/([^?\s\"'<>)]+)(\?[^\s\"'<>)]*)?")


def rename(name):
    return re.sub(r"^admin-", "vaasal-admin-", re.sub(r"^thar+a+i", "vaasal", name))


def rename_path(path):
    """Collection names change, record ids do not."""
    return "/".join(rename(s) if i % 2 == 0 else s for i, s in enumerate(path.split("/")))


def rename_file(path):
    """Only the top folder carries the app's name."""
    return re.sub(r"^thar+a+i", "vaasal", path)


def shape(path):
    return "/".join(s if i % 2 == 0 else "*" for i, s in enumerate(path.split("/")))


class Staging:
    def __init__(self, target):
        project = Project(target)
        if target == "emulator":
            project.documents = project.documents.replace("/(default)/", "/vaasal-staging/")
            project.bucket = f"{project.id}-vaasal-staging"
        self.id, self.token, self.new, self.new_bucket = project.id, project.token, project.documents, project.bucket
        if "/databases/vaasal-staging/" not in self.new or not self.new_bucket.endswith("-vaasal-staging"):
            sys.exit("env/staging.json does not point at Vaasal's own database and bucket. Stopped.")
        self.old, self.old_bucket = self.new.replace("/vaasal-staging/", "/(default)/"), f"{self.id}.appspot.com"
        storage = "https://storage.googleapis.com" if target == "staging" else project.files.split("/v0/")[0]
        self.objects = f"{storage}/storage/v1/b" if target == "staging" else f"{storage}/b"
        self.kept, self.project, self.links = threading.local(), project, project.files.split("/b/")[0] + "/b"

    def call(self, url, body=None, method="POST"):
        """One open connection per thread, because there are thousands of small requests."""
        at = urllib.parse.urlsplit(url)
        # The main database and bucket are only ever read.
        reads = method == "GET" or re.search(r":(listCollectionIds|batchGet)$", at.path)
        if not reads and not (url.startswith(self.new.rsplit("/", 1)[0]) or f"/rewriteTo/b/{self.new_bucket}/" in url
                             or url.startswith(f"{self.objects}/{self.new_bucket}/o/")):
            raise AssertionError(f"would write outside Vaasal's own space: {url}")
        headers = {"Authorization": f"Bearer {self.token}", "x-goog-user-project": self.id, "Content-Type": "application/json"}
        for attempt in range(4):
            try:
                if not getattr(self.kept, at.netloc, None):
                    kind = http.client.HTTPSConnection if at.scheme == "https" else http.client.HTTPConnection
                    setattr(self.kept, at.netloc, kind(at.netloc, timeout=90))
                connection = getattr(self.kept, at.netloc)
                connection.request(method, at.path + (f"?{at.query}" if at.query else ""), body and json.dumps(body), headers)
                response = connection.getresponse()
                data = response.read()
            except (OSError, http.client.HTTPException):
                setattr(self.kept, at.netloc, None)
                if attempt == 3: raise
                continue
            if response.status in (429, 500, 503) and attempt < 3:
                threading.Event().wait(2 ** attempt)
                continue
            return response.status, json.loads(data or b"{}")

    def ok(self, *args, **more):
        status, answer = self.call(*args, **more)
        if status != 200:
            sys.exit(f"Stopped: the project refused a request ({status}). {json.dumps(answer)[:300]}")
        return answer

    def collections(self, parent):
        found, token = [], ""
        while True:
            r = self.ok(f"{parent}:listCollectionIds", {"pageSize": 300, **({"pageToken": token} if token else {})})
            found, token = found + r.get("collectionIds", []), r.get("nextPageToken")
            if not token: return found

    def read(self, collection, into):
        """Reads one collection. Also returns ids that only exist as parents of nested records."""
        paths, token = [], ""
        while True:
            r = self.ok(f"{self.old}/{urllib.parse.quote(collection)}?pageSize=300&showMissing=true&pageToken={urllib.parse.quote(token)}", method="GET")
            for d in r.get("documents", []):
                path = d["name"].split("/documents/", 1)[1]
                paths.append(path)
                if "createTime" in d: into[path] = d.get("fields", {})
            token = r.get("nextPageToken")
            if not token: return paths

    def files(self, bucket):
        found, token = {}, ""
        while True:
            r = self.ok(f"{self.objects}/{bucket}/o?maxResults=1000&pageToken={urllib.parse.quote(token)}", method="GET")
            for f in r.get("items", []):
                found[f["name"]] = {"md5": f.get("md5Hash"), "size": int(f.get("size", 0)),
                                    "token": (f.get("metadata") or {}).get("firebaseStorageDownloadTokens", "").split(",")[0]}
            token = r.get("nextPageToken")
            if not token: return found

    def records(self, paths):
        root, found = self.new.split("/v1/")[1], {}
        for d in self.ok(f"{self.new}:batchGet", {"documents": [f"{root}/{p}" for p in paths]}):
            if "found" in d: found[d["found"]["name"].split("/documents/", 1)[1]] = d["found"]
        return found


def strings(value):
    """Every text in a record."""
    if "stringValue" in value: yield value["stringValue"]
    for v in value.get("mapValue", {}).get("fields", {}).values(): yield from strings(v)
    for v in value.get("arrayValue", {}).get("values", []): yield from strings(v)


def link_target(match, bucket):
    if match[2] != bucket or (match[1] == "gs://") != (match[3] == "/"): return None
    return match[4] if match[1] == "gs://" else urllib.parse.unquote(match[4])


def public_target(match, bucket):
    return urllib.parse.unquote(match[2]) if match[1] == bucket else None


def convert(value, staging, files, public=True):
    """The value as it belongs in the new database. Without public, older public links stay as they are."""
    if "referenceValue" in value:
        root, path = value["referenceValue"].split("/documents/", 1)
        return {"referenceValue": f"{root.replace('/(default)', '/vaasal-staging')}/documents/{rename_path(path)}"} if WANTED.match(path) else value
    if "stringValue" in value:
        def link(m):
            path = link_target(m, staging.old_bucket)
            if path not in files: return m[0]
            to = rename_file(path)
            if m[1] == "gs://": return f"gs://{staging.new_bucket}/{to}{m[5] or ''}"
            query = m[5] or "?alt=media"
            if "token=" not in query and files[path]["token"]: query += f"&token={files[path]['token']}"
            return f"{m[1]}{staging.new_bucket}/o/{urllib.parse.quote(to, safe='')}{query}"
        def public_link(m):
            path = public_target(m, staging.old_bucket)
            if path not in files: return m[0]
            return f"{staging.links}/{staging.new_bucket}/o/{urllib.parse.quote(rename_file(path), safe='')}?alt=media&token={files[path]['token']}"
        text = value["stringValue"]
        if public: text = PUBLIC.sub(public_link, text)
        return {"stringValue": rename_file(text) if text in files else LINK.sub(link, text)}
    if "mapValue" in value:
        return {"mapValue": {"fields": {k: convert(v, staging, files, public) for k, v in value["mapValue"].get("fields", {}).items()}}}
    if "arrayValue" in value:
        return {"arrayValue": {"values": [convert(v, staging, files, public) for v in value["arrayValue"].get("values", [])]}}
    return value


def same(a, b):
    """Equal, whether or not an empty list or map is spelled out."""
    def plain(v):
        if isinstance(v, dict): return {k: x for k, x in ((k, plain(x)) for k, x in v.items()) if x not in ([], {})}
        return [plain(x) for x in v] if isinstance(v, list) else v
    return plain(a) == plain(b)


def chunks(items, size):
    return [items[i:i + size] for i in range(0, len(items), size)]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--apply", action="store_true", help="copy; without this nothing is written")
    parser.add_argument("--emulator", action="store_true", help="use the local emulators, for testing this script")
    args = parser.parse_args()
    staging = Staging("emulator" if args.emulator else "staging")
    with ThreadPoolExecutor(40) as pool:
        listing = pool.submit(staging.files, staging.old_bucket)
        already = pool.submit(staging.files, staging.new_bucket)
        old, level = {}, [c for c in staging.collections(staging.old) if WANTED.match(c)]
        while level:
            paths = [p for found in pool.map(lambda c: staging.read(c, old), level) for p in found]
            nested = pool.map(lambda p: staging.collections(f"{staging.old}/{urllib.parse.quote(p)}"), paths)
            level = [f"{p}/{c}" for p, names in zip(paths, nested) for c in names]
        there, in_new = listing.result(), already.result()

        # Which files
        users = {p.split("/")[1] for p in old if re.fullmatch(r"tharaai-users/[^/]+", p)}
        texts = [s for fields in old.values() for v in fields.values() for s in strings(v)]
        linked = {link_target(m, staging.old_bucket) for s in texts for m in LINK.finditer(s)} | {s for s in texts if s in there}
        linked |= {public_target(m, staging.old_bucket) for s in texts for m in PUBLIC.finditer(s)}
        linked.discard(None)
        vaasal_folder = re.compile(r"thar+a+i-|documents/|job-|bill-attachments/|consultants/|consult-job-")
        wanted = {f for f in there if f in linked or re.match(r"thar+a+i-", f)
                  or (vaasal_folder.match(f) and any(s in users for s in f.split("/")))}
        clash = sorted(f for f in wanted if rename_file(f) in in_new and in_new[rename_file(f)]["md5"] != there[f]["md5"])
        files = {f: dict(there[f]) for f in wanted if f not in clash}
        no_token = [f for f in sorted(files) if not files[f]["token"]]
        for f in no_token: files[f]["token"] = in_new.get(rename_file(f), {}).get("token") or str(uuid.uuid4())
        to_copy = [f for f in sorted(files) if rename_file(f) not in in_new]

        # Which records
        new = {rename_path(p): {k: convert(v, staging, files) for k, v in fields.items()} for p, fields in old.items()}
        if len(new) != len(old): sys.exit("Stopped: two old records would get the same new name.")
        found_new = {}
        for found in pool.map(staging.records, chunks(sorted(new), 100)): found_new.update(found)
        present = set(found_new)
        demo = staging.project.manifest()
        stand_ins = {p for p in present & demo["documents"] if p.split("/")[0] in SHARED}
        present -= stand_ins
        to_write = [p for p in sorted(new) if p not in present]
        first = {rename_path(p): fields for p, fields in old.items()}
        repairs = {}
        for p in sorted(present):
            now = found_new[p].get("fields", {})
            wrong = [k for k in new[p] if k in now and not same(now[k], new[p][k]) and same(now[k], convert(first[p][k], staging, files, public=False))]
            if wrong: repairs[p] = {k: new[p][k] for k in wrong}

        print(f"{'COPYING' if args.apply else 'PREVIEW, nothing is written'}: {staging.id}, main database -> vaasal-staging\n")
        kinds, skipped = collections.Counter(map(shape, old)), collections.Counter(shape(p) for p in present)
        for kind, n in sorted(kinds.items()):
            to = rename_path(kind)
            print(f"{n:6}  {kind}" + (f"  ->  {to}" if to != kind else "") + (f"   ({skipped[to]} already there, left alone)" if skipped[to] else ""))
        print(f"\nRecords: {len(new)} found, {len(to_write)} to copy, {len(present)} already there."
              + (f" {len(stand_ins)} of them replace the demo's stand-ins." if stand_ins else "")
              + (f" {len(repairs)} copied earlier need their links repaired." if repairs else ""))
        print(f"Files: {len(wanted)} found, {len(to_copy)} to copy ({sum(files[f]['size'] for f in to_copy) / 1e6:.0f} MB), "
              f"{len(files) - len(to_copy)} already there, {len(clash)} left alone because another file has that name.")
        print(f"Linked files that no longer exist in the main bucket: {len(linked - there.keys())}.")
        print(f"Files that need a new link token: {len(no_token)}.")
        after = [s for fields in new.values() for v in fields.values() for s in strings(v)]
        print(f"Links to the main bucket that stay as they are: {sum(link_target(m, staging.old_bucket) is not None for s in after for m in LINK.finditer(s)) + sum(m[1] == staging.old_bucket for s in after for m in PUBLIC.finditer(s))}.")
        print(f"Links to other places: {dict(collections.Counter(m[2] for s in after for m in LINK.finditer(s) if m[2] not in (staging.old_bucket, staging.new_bucket)))}.")
        fields_with_old_name = collections.Counter(f"{shape(p)} {k}" for p, f in new.items() for k, v in f.items() if any(re.search("thar+a+i", s, re.I) for s in strings(v)))
        print(f"Fields whose text still has the old name (not changed): {dict(fields_with_old_name)}.")
        if not args.apply: return

        # Files first, so no record points at a file that is not there
        def copy(f):
            q = lambda s: urllib.parse.quote(s, safe="")
            url, token = f"{staging.objects}/{staging.old_bucket}/o/{q(f)}/rewriteTo/b/{staging.new_bucket}/o/{q(rename_file(f))}?ifGenerationMatch=0", ""
            while True:
                status, r = staging.call(url + (f"&rewriteToken={q(token)}" if token else ""))
                if status != 200: return f"{f.split('/')[0]}: {status}"
                token = r.get("rewriteToken")
                if r.get("done", True): return None
        failed = [e for e in pool.map(copy, to_copy) if e]
        if failed: sys.exit(f"Stopped before writing any record: {len(failed)} files were not copied. {failed[:5]}")

        def give_token(f):
            status, _ = staging.call(f"{staging.objects}/{staging.new_bucket}/o/{urllib.parse.quote(rename_file(f), safe='')}",
                                     {"metadata": {"firebaseStorageDownloadTokens": files[f]["token"]}}, "PATCH")
            return None if status == 200 else f"{f.split('/')[0]}: {status}"
        failed = [e for e in pool.map(give_token, [f for f in no_token if not in_new.get(rename_file(f), {}).get("token")]) if e]
        if failed: sys.exit(f"Stopped before writing any record: {len(failed)} files got no link. {failed[:5]}")

        root = staging.new.split("/v1/")[1]
        batches, size = [[]], 0
        for p in to_write:
            weight = len(json.dumps(new[p]))
            if len(batches[-1]) == 100 or size + weight > 4_000_000: batches.append([]); size = 0
            batches[-1].append(p); size += weight

        def write(batch):
            if not batch: return []
            r = staging.ok(f"{staging.new}:batchWrite", {"writes": [
                {"update": {"name": f"{root}/{p}", "fields": new[p]}, **({} if p in stand_ins else {"currentDocument": {"exists": False}})} for p in batch]})
            return [f"{shape(p)}: {s.get('message')}" for p, s in zip(batch, r["status"]) if s.get("code")]
        problems = [e for errors in pool.map(write, batches) for e in errors]

        def repair(batch):
            r = staging.ok(f"{staging.new}:batchWrite", {"writes": [
                {"update": {"name": f"{root}/{p}", "fields": repairs[p]}, "updateMask": {"fieldPaths": [f"`{k}`" for k in repairs[p]]},
                 "currentDocument": {"updateTime": found_new[p]["updateTime"]}} for p in batch]})
            return [f"{shape(p)}: {s.get('message')}" for p, s in zip(batch, r["status"]) if s.get("code")]
        problems += [e for errors in pool.map(repair, chunks(sorted(repairs), 20)) for e in errors]

        if stand_ins and not problems:
            staging.project.save_manifest({**demo, "documents": demo["documents"] - stand_ins})

        # Read everything back
        back = {}
        for found in pool.map(staging.records, chunks(to_write + sorted(repairs), 50)): back.update(found)
        now = lambda p: back.get(p, {}).get("fields", {})
        wrong = [p for p in to_write if not same(now(p), new[p])]
        wrong += [p for p in repairs if not same(now(p), {**found_new[p].get("fields", {}), **repairs[p]})]
        in_new = staging.files(staging.new_bucket)
        bad = [f for f in files if in_new.get(rename_file(f), {}).get("md5") != files[f]["md5"] or in_new[rename_file(f)]["token"] != files[f]["token"]]
        print(f"\nCopied {len(to_write) - len(problems)} records and {len(to_copy)} files, and repaired links in {len(repairs)} records.")
        print(f"Read back: {len(wrong)} records differ, {len(bad)} files differ.")
        for line in problems[:10] + [shape(p) for p in wrong[:10]] + [f.split("/")[0] for f in bad[:10]]: print("  ", line)
        if problems or wrong or bad: sys.exit(2)


if __name__ == "__main__":
    main()
