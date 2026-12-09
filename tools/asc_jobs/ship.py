"""Resubmits one iOS app from a manifest in tools/asc_jobs/ship/<app>.json.

BODY: {"app": "<app>", "step": "prepare" | "finalize" | "submit"}
  prepare  - listing text, review notes, then replaces the screenshots with reservations (prints upload operations)
  finalize - commits the uploaded screenshots, sets their order, waits until Apple has processed them
  submit   - attaches the build, then submits the version for review (release type is left as it is)
Never prints contact details (the repository and its logs are public).
"""
import json
import os
import sys
import time
from pathlib import Path

from asc import api, pages

ARG = json.loads(os.environ["BODY"])
M = json.loads((Path("tools/asc_jobs/ship") / (ARG["app"] + ".json")).read_text(encoding="utf-8"))
APP = M["appId"]
EDITABLE = {"DEVELOPER_REJECTED", "REJECTED", "PREPARE_FOR_SUBMISSION", "METADATA_REJECTED", "INVALID_BINARY"}


def need(method, path, body=None):
    status, data = api(method, path, body, quiet=True)
    if status >= 300:
        errors = [(e.get("code"), e.get("detail"), e.get("meta")) for e in (data or {}).get("errors", [])]
        sys.exit(f"FAILED {method} {path.split('?')[0]} HTTP {status}: {errors}")
    return data


def version():
    found = need("GET", f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&fields[appStoreVersions]=versionString,appStoreState")["data"]
    editable = [v for v in found if v["attributes"]["appStoreState"] in EDITABLE]
    if len(editable) != 1:
        sys.exit(f"FAILED expected one editable version, got {[v['attributes'] for v in found]}")
    print("version", editable[0]["attributes"])
    return editable[0]["id"]


def localization(vid):
    items = need("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations")["data"]
    en = [x for x in items if x["attributes"]["locale"] == "en-US"]
    print("locales", [x["attributes"]["locale"] for x in items])
    return en[0]


def sets_of(lid):
    out = {}
    for s in need("GET", f"/v1/appStoreVersionLocalizations/{lid}/appScreenshotSets?limit=50")["data"]:
        shots = need("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots?limit=50")["data"]
        out[s["attributes"]["screenshotDisplayType"]] = (s["id"], shots)
    return out


def prepare():
    vid = version()
    loc = localization(vid)
    want = {k: M[k] for k in ("description", "promotionalText", "keywords") if M.get(k)}
    changed = {k: v for k, v in want.items() if (loc["attributes"].get(k) or "").strip() != v.strip()}
    if changed:
        need("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}",
             {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": changed}})
    print("text updated:", sorted(changed))

    detail = need("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail?fields[appStoreReviewDetails]=notes")["data"]
    need("PATCH", f"/v1/appStoreReviewDetails/{detail['id']}",
         {"data": {"type": "appStoreReviewDetails", "id": detail["id"], "attributes": {"notes": M["notes"]}}})
    print("review notes updated:", len(M["notes"]), "characters")

    if M.get("subtitle"):
        infos = need("GET", f"/v1/apps/{APP}/appInfos")["data"]
        for info in infos:
            state = info["attributes"].get("appStoreState") or info["attributes"].get("state")
            for x in need("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]:
                if x["attributes"]["locale"] != "en-US":
                    continue
                print("name/subtitle now:", x["attributes"]["name"], "/", x["attributes"].get("subtitle"), state)
                if state in EDITABLE and x["attributes"].get("subtitle") != M["subtitle"]:
                    need("PATCH", f"/v1/appInfoLocalizations/{x['id']}",
                         {"data": {"type": "appInfoLocalizations", "id": x["id"], "attributes": {"subtitle": M["subtitle"]}}})
                    print("subtitle updated:", M["subtitle"])

    existing = sets_of(loc["id"])
    print("screenshot sets:", {k: len(v[1]) for k, v in existing.items()})
    for kind, files in M["shots"].items():
        if kind in existing:
            sid, shots = existing[kind]
            for shot in shots:
                need("DELETE", f"/v1/appScreenshots/{shot['id']}")
        else:
            sid = need("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                       "attributes": {"screenshotDisplayType": kind},
                       "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]["id"]
        for name, size, _ in files:
            made = need("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots",
                        "attributes": {"fileName": name, "fileSize": size},
                        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": sid}}}}})["data"]
            print("UPLOAD " + json.dumps({"name": name, "ops": made["attributes"]["uploadOperations"]}, separators=(",", ":")))


def finalize():
    loc = localization(version())
    existing = sets_of(loc["id"])
    for kind, files in M["shots"].items():
        sid, shots = existing[kind]
        by_name = {s["attributes"]["fileName"]: s for s in shots}
        order = []
        for name, _, md5 in files:
            shot = by_name[name]
            if (shot["attributes"].get("assetDeliveryState") or {}).get("state") == "AWAITING_UPLOAD":
                need("PATCH", f"/v1/appScreenshots/{shot['id']}", {"data": {"type": "appScreenshots", "id": shot["id"],
                     "attributes": {"uploaded": True, "sourceFileChecksum": md5}}})
            order.append({"type": "appScreenshots", "id": shot["id"]})
        need("PATCH", f"/v1/appScreenshotSets/{sid}/relationships/appScreenshots", {"data": order})
    for _ in range(40):
        states = {k: [(s["attributes"].get("assetDeliveryState") or {}).get("state") for s in v[1]] for k, v in sets_of(loc["id"]).items()}
        flat = [s for v in states.values() for s in v]
        if flat and all(s in ("COMPLETE", "FAILED") for s in flat):
            break
        time.sleep(15)
    for k, v in states.items():
        print(k, len(v), {s: v.count(s) for s in set(v)})
    if any(s != "COMPLETE" for s in flat):
        sys.exit("FAILED not every screenshot is COMPLETE")


def submit():
    vid = version()
    number = str(M["buildNumber"])
    build = None
    for _ in range(60):
        found = need("GET", f"/v1/builds?filter[app]={APP}&filter[version]={number}&fields[builds]=version,processingState")["data"]
        if found and found[0]["attributes"]["processingState"] == "VALID":
            build = found[0]["id"]
            break
        print("build", number, "state", [f["attributes"]["processingState"] for f in found] or "not listed yet")
        time.sleep(20)
    if not build:
        sys.exit("FAILED build not processed")
    need("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": build}})
    attached = need("GET", f"/v1/appStoreVersions/{vid}/build?fields[builds]=version")["data"]["attributes"]["version"]
    print("attached build", attached)
    if attached != number:
        sys.exit("FAILED wrong build attached")
    if ARG.get("attachOnly"):
        return  # a rejected version is answered and resubmitted by hand in App Store Connect

    open_states = "READY_FOR_REVIEW,UNRESOLVED_ISSUES"
    subs = need("GET", f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS&filter[state]={open_states}")["data"]
    for sub in subs:
        if sub["attributes"]["state"] == "UNRESOLVED_ISSUES":
            # The rejected submission is closed; the fixed version goes in a new one.
            need("PATCH", f"/v1/reviewSubmissions/{sub['id']}", {"data": {"type": "reviewSubmissions", "id": sub["id"], "attributes": {"canceled": True}}})
            print("closed rejected submission")
            for _ in range(30):
                state = need("GET", f"/v1/reviewSubmissions/{sub['id']}")["data"]["attributes"]["state"]
                if state not in ("CANCELING", "UNRESOLVED_ISSUES"):
                    break
                time.sleep(10)
    drafts = [s for s in need("GET", f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW")["data"]]
    if drafts:
        sub_id = drafts[0]["id"]
    else:
        sub_id = need("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
                      "relationships": {"app": {"data": {"type": "apps", "id": APP}}}}})["data"]["id"]
    items = need("GET", f"/v1/reviewSubmissions/{sub_id}/items")["data"]
    if not items:
        need("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub_id}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
    need("PATCH", f"/v1/reviewSubmissions/{sub_id}", {"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}})
    time.sleep(10)
    print("submission", need("GET", f"/v1/reviewSubmissions/{sub_id}")["data"]["attributes"]["state"])
    print("version now", need("GET", f"/v1/appStoreVersions/{vid}?fields[appStoreVersions]=appStoreState,releaseType")["data"]["attributes"])


{"prepare": prepare, "finalize": finalize, "submit": submit}[ARG["step"]]()
