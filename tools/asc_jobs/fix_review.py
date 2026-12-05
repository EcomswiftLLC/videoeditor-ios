"""Applies the App Review 2.3.7 / 2.3.10 listing fixes listed in fix_manifest.json and resubmits the changed apps.

Run from CI: python tools/asc.py job tools/asc_jobs/fix_review.py
Per app: updates promotional text, then (only if screenshots, text or build must change) takes the version out of the
waiting queue, replaces or deletes the named screenshots, attaches the new build and submits again.
The release type is never changed. Safe to re-run: work already done is detected by checksum and skipped.
"""
import hashlib
import json
import time
import traceback
from pathlib import Path

import requests

from asc import api, pages

MANIFEST = json.loads(Path("tools/asc_jobs/fix_manifest.json").read_text(encoding="utf-8"))
EDITABLE = ("PREPARE_FOR_SUBMISSION", "REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "INVALID_BINARY")


class Stop(Exception):
    pass


def must(status, what):
    if status not in (200, 201, 202, 204):
        raise Stop(f"{what} failed with HTTP {status}")


def version_of(app_id):
    return list(pages(f"/v1/apps/{app_id}/appStoreVersions?filter[platform]=IOS"))[0]


def submissions(app_id):
    return list(pages(f"/v1/apps/{app_id}/reviewSubmissions"))


def shots_of(set_id):
    return list(pages(f"/v1/appScreenshotSets/{set_id}/appScreenshots"))


def upload(set_id, name, blob):
    status, data = api("POST", "/v1/appScreenshots", {"data": {
        "type": "appScreenshots", "attributes": {"fileName": name, "fileSize": len(blob)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})
    must(status, f"reserve {name}")
    shot = data["data"]
    for op in shot["attributes"]["uploadOperations"]:
        chunk = blob[op["offset"]: op["offset"] + op["length"]]
        headers = {h["name"]: h["value"] for h in op["requestHeaders"]}
        r = requests.request(op["method"], op["url"], headers=headers, data=chunk, timeout=300)
        if r.status_code >= 300:
            raise Stop(f"chunk upload of {name} failed with HTTP {r.status_code}")
    status, _ = api("PATCH", f"/v1/appScreenshots/{shot['id']}", {"data": {
        "type": "appScreenshots", "id": shot["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(blob).hexdigest()}}})
    must(status, f"commit {name}")
    return shot["id"]


def fetch(item):
    url = f"https://raw.githubusercontent.com/EcomswiftLLC/{item['repo']}/{item.get('ref', 'main')}/{item['path']}"
    r = requests.get(url, timeout=120)
    r.raise_for_status()
    if hashlib.md5(r.content).hexdigest() != item["new"]:
        raise Stop(f"checksum of {url} does not match the manifest")
    return r.content


def plan_sets(loc_id, entry):
    """Returns the screenshot sets that still need work."""
    todo = []
    for s in pages(f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets"):
        kind = s["attributes"]["screenshotDisplayType"]
        replace = entry.get("replace", {}).get(kind, [])
        delete = entry.get("delete", {}).get(kind, [])
        sums = [x["attributes"].get("sourceFileChecksum") for x in shots_of(s["id"])]
        replace = [r for r in replace if r["new"] not in sums]
        delete = [d for d in delete if d in sums]
        if replace or delete:
            todo.append((s["id"], kind, replace, delete))
    return todo


def withdraw(app_id):
    """Takes a waiting (or in review) submission back so the version can be edited."""
    for sub in submissions(app_id):
        if sub["attributes"]["state"] in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
            status, _ = api("PATCH", f"/v1/reviewSubmissions/{sub['id']}", {"data": {
                "type": "reviewSubmissions", "id": sub["id"], "attributes": {"canceled": True}}})
            must(status, "withdraw submission")
            print("  withdrew submission", sub["id"], "was", sub["attributes"]["state"])
    for _ in range(60):
        state = version_of(app_id)["attributes"]["appStoreState"]
        busy = [x for x in submissions(app_id) if x["attributes"]["state"] in ("CANCELING", "WAITING_FOR_REVIEW", "IN_REVIEW")]
        if state in EDITABLE and not busy:
            return
        time.sleep(5)
    raise Stop(f"version did not become editable, state {state}")


def apply_sets(todo):
    for set_id, kind, replace, delete in todo:
        shots = shots_of(set_id)
        order = [x["id"] for x in shots]
        by_sum = {x["attributes"].get("sourceFileChecksum"): x["id"] for x in shots}
        blobs = {r["new"]: fetch(r) for r in replace}  # fetch and verify everything before deleting anything
        for checksum in delete:
            status, _ = api("DELETE", f"/v1/appScreenshots/{by_sum[checksum]}")
            must(status, "delete screenshot")
            order.remove(by_sum[checksum])
            print(" ", kind, "deleted one screenshot")
        for r in replace:
            old_id = by_sum.get(r["old"])
            if old_id:
                position = order.index(old_id)
                status, _ = api("DELETE", f"/v1/appScreenshots/{old_id}")
                must(status, "delete old screenshot")
                order.remove(old_id)
            else:
                # An earlier run deleted the old one but could not upload: put it back by file-name order.
                names = {x["id"]: x["attributes"]["fileName"] for x in shots_of(set_id)}
                position = sum(1 for i in order if names.get(i, "") < r["file"])
            order.insert(position, upload(set_id, r["file"], blobs[r["new"]]))
            print(" ", kind, "replaced", r["file"])
        status, _ = api("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
                        {"data": [{"type": "appScreenshots", "id": i} for i in order]})
        must(status, "set screenshot order")
        for _ in range(60):
            states = [x["attributes"].get("assetDeliveryState", {}).get("state") for x in shots_of(set_id)]
            if all(x == "COMPLETE" for x in states):
                break
            if "FAILED" in states:
                raise Stop(f"a screenshot failed processing in {kind}")
            time.sleep(5)
        else:
            raise Stop(f"screenshots still processing in {kind}: {states}")
        print(" ", kind, "now", len(states), "screenshots, all COMPLETE")


def attach_build(app_id, version_id, number):
    for _ in range(80):
        found = list(pages(f"/v1/builds?filter[app]={app_id}&filter[version]={number}"))
        if found and found[0]["attributes"]["processingState"] == "VALID":
            break
        if found and found[0]["attributes"]["processingState"] in ("FAILED", "INVALID"):
            raise Stop("build processing failed")
        time.sleep(15)
    else:
        raise Stop(f"build {number} is not VALID yet")
    build = found[0]
    if build["attributes"].get("usesNonExemptEncryption") is None:
        status, _ = api("PATCH", f"/v1/builds/{build['id']}", {"data": {
            "type": "builds", "id": build["id"], "attributes": {"usesNonExemptEncryption": False}}})
        must(status, "export compliance")
    status, _ = api("PATCH", f"/v1/appStoreVersions/{version_id}/relationships/build",
                    {"data": {"type": "builds", "id": build["id"]}})
    must(status, "attach build")
    print("  attached build", number)


def submit(app_id, version_id):
    subs = submissions(app_id)
    rejected = [x for x in subs if x["attributes"]["state"] == "UNRESOLVED_ISSUES"]
    if rejected:
        sid = rejected[0]["id"]
        ok = True
        for item in pages(f"/v1/reviewSubmissions/{sid}/items"):
            status, _ = api("PATCH", f"/v1/reviewSubmissionItems/{item['id']}", {"data": {
                "type": "reviewSubmissionItems", "id": item["id"], "attributes": {"resolved": True}}})
            ok = ok and status == 200
        if ok:
            status, _ = api("PATCH", f"/v1/reviewSubmissions/{sid}", {"data": {
                "type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
            if status == 200:
                print("  resubmitted the rejected submission", sid)
                return
        print("  could not resubmit in place, cancelling and creating a new submission")
        api("PATCH", f"/v1/reviewSubmissions/{sid}", {"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"canceled": True}}})
        for _ in range(60):
            if not [x for x in submissions(app_id) if x["attributes"]["state"] in ("CANCELING", "UNRESOLVED_ISSUES")]:
                break
            time.sleep(5)
    drafts = [x for x in submissions(app_id) if x["attributes"]["state"] == "READY_FOR_REVIEW"]
    if drafts:
        sid = drafts[0]["id"]
    else:
        status, data = api("POST", "/v1/reviewSubmissions", {"data": {
            "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
        must(status, "create submission")
        sid = data["data"]["id"]
    if not list(pages(f"/v1/reviewSubmissions/{sid}/items")):
        for attempt in range(6):
            status, _ = api("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}},
                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}})
            if status == 201:
                break
            time.sleep(15)
        must(status, "add version to submission")
    status, _ = api("PATCH", f"/v1/reviewSubmissions/{sid}", {"data": {
        "type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
    must(status, "submit")
    print("  submitted", sid)


results = []
for entry in MANIFEST["apps"]:
    app_id = entry["app"]
    print("\n==", entry["name"])
    try:
        v = version_of(app_id)
        vid, state = v["id"], v["attributes"]["appStoreState"]
        if state in ("READY_FOR_SALE", "PENDING_DEVELOPER_RELEASE"):
            results.append((entry["name"], f"left alone, already {state}"))
            print("  already approved:", state)
            continue
        loc = next(l for l in pages(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations") if l["attributes"]["locale"] == "en-US")
        promo = entry.get("promo")
        if promo and loc["attributes"].get("promotionalText") != promo:
            status, _ = api("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
                "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"promotionalText": promo}}})
            must(status, "promotional text")
            print("  promotional text updated")
        todo = plan_sets(loc["id"], entry)
        text = {k: val for k, val in entry.get("text", {}).items() if loc["attributes"].get(k) != val}
        build = entry.get("build")
        if build:
            _, current = api("GET", f"/v1/appStoreVersions/{vid}/build")
            current = (current or {}).get("data")
            if current and current["attributes"]["version"] == build:
                build = None
        needs_listing = bool(entry.get("replace") or entry.get("delete") or entry.get("text") or entry.get("build"))
        changes = bool(todo or text or build)
        if changes:
            if state not in EDITABLE:
                withdraw(app_id)
            if text:
                status, _ = api("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
                    "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": text}})
                must(status, "listing text")
                print("  updated", ", ".join(text))
            apply_sets(todo)
            if build:
                attach_build(app_id, vid, build)
        state = version_of(app_id)["attributes"]["appStoreState"]
        if needs_listing and state in EDITABLE:
            submit(app_id, vid)
            time.sleep(5)
        v = version_of(app_id)["attributes"]
        results.append((entry["name"], f"{v['appStoreState']} release={v.get('releaseType')}"))
    except Exception as error:  # one app must not stop the others
        traceback.print_exc(limit=2)
        results.append((entry["name"], f"FAILED: {error}"))

print()
for name, outcome in results:
    print("RESULT", name, "|", outcome)
