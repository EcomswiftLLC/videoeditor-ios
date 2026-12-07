"""Ships the iOS 16 builds. Apps to handle are listed in tools/asc_jobs/targets.txt (one name per line).

Per app: newest build must be VALID, not expired, uploaded after CUTOFF and have minOsVersion 16.x.
 - WAITING_FOR_REVIEW: cancel the review submission, attach the build, fix the description, submit again.
 - PREPARE_FOR_SUBMISSION / DEVELOPER_REJECTED / REJECTED: attach, fix the description, submit.
 - READY_FOR_SALE (and other closed states): create the next version, attach, fix the description, add what's new, submit.
 - IN_REVIEW and PENDING_DEVELOPER_RELEASE are never touched (reported only).
"""
import time
from datetime import datetime, timezone
from pathlib import Path

from asc import api, pages

APPS = {"Aperta": "6836010352", "CareerKit": "6835751843", "Folia": "6836099515", "Lustra": "6839164457",
        "Kelvara": "6840665113", "PhotoAnimator": "6836546948", "Clarivo": "6839258428",
        "Shrinkly": "6836742081", "Fluxa": "6836751803", "Montara": "6840748277"}
CUTOFF = "2026-12-07T19:00:00"          # builds uploaded before this are not the builds being shipped
NEXT_VERSION = {"PhotoAnimator": "1.0.2", "CareerKit": "1.1.0"}
PEOPLE_ONLY = {
    "Aperta": "On iOS 16, cutting out a background or subject works for people only. iOS 17 and later also finds pets and objects.",
    "Kelvara": "On iOS 16, the Subject and Background masks find people only. iOS 17 and later also finds pets and objects.",
    "PhotoAnimator": "On iOS 16, the subject for depth effects is found for people only. iOS 17 and later also finds pets and objects.",
}
WHATS_NEW = {
    "PhotoAnimator": ("- Adding a photo opens the editor right away, and preset previews appear sooner.\n"
                      "- More natural water, cloud and wind motion.\n"
                      "- New: Keep people still, so flow and effects leave people untouched.\n"
                      "- Change a preset's speed, or remove it.\n"
                      "- Smoother preview playback.\n"
                      "- The Export button sits clear of the status bar."),
    "CareerKit": "Now works on iPhone and iPad with iOS 16 or later.",
}
MARKERS = ("Questions or ideas?", "Privacy policy:", "Terms of use:", "Support:", "Kelvara is made by", "Montara is made by")


def fix_description(name, d):
    d = d.replace("iOS 17 or later", "iOS 16 or later").replace("iOS 17.0 or later", "iOS 16.0 or later")
    note = PEOPLE_ONLY.get(name)
    if note and note not in d:
        idx = [d.find(m) for m in MARKERS if d.find(m) >= 0]
        cut = min(idx) if idx else len(d)
        d = d[:cut].rstrip() + "\n\n" + note + "\n\n" + d[cut:] if cut < len(d) else d.rstrip() + "\n\n" + note
    return d.strip()


def newest_build(app):
    st, d = api("GET", f"/v1/builds?filter[app]={app}&sort=-uploadedDate&limit=3")
    bs = (d or {}).get("data", [])
    if not bs:
        return None, "no builds"
    b = bs[0]
    a = b["attributes"]
    print("  newest build", a["version"], a["processingState"], a["uploadedDate"], "minOS", a.get("minOsVersion"))
    if a["processingState"] != "VALID" or a.get("expired"):
        return None, "newest build not ready (" + a["processingState"] + ")"
    if datetime.fromisoformat(a["uploadedDate"]).astimezone(timezone.utc).replace(tzinfo=None) < datetime.fromisoformat(CUTOFF):
        return None, "newest build is older than the iOS 16 release run"
    if not str(a.get("minOsVersion", "")).startswith("16"):
        return None, "newest build minOS is not 16"
    return b, None


def en_loc(vid):
    return next((l for l in pages(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations") if l["attributes"]["locale"] == "en-US"), None)


def submit(app, vid):
    subs = list(pages(f"/v1/apps/{app}/reviewSubmissions"))
    busy = [x for x in subs if x["attributes"]["state"] in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES", "CANCELING", "COMPLETING")]
    if busy:
        print("  submission still busy:", [(x["id"], x["attributes"]["state"]) for x in busy])
        return False
    drafts = [x for x in subs if x["attributes"]["state"] == "READY_FOR_REVIEW"]
    if drafts:
        sid = drafts[0]["id"]
    else:
        st, d = api("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"}, "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})
        sid = d["data"]["id"]
    items = list(pages(f"/v1/reviewSubmissions/{sid}/items"))
    if not any((i.get("relationships", {}).get("appStoreVersion", {}).get("data") or {}).get("id") == vid for i in items):
        api("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}}, "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
    st, d = api("PATCH", f"/v1/reviewSubmissions/{sid}", {"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
    print("  submit", st, d and d["data"]["attributes"]["state"])
    return st == 200


targets = [t.strip() for t in Path("tools/asc_jobs/targets.txt").read_text().splitlines() if t.strip() and not t.startswith("#")]
for name in targets:
    app = APPS[name]
    print("\n=====", name)
    build, why = newest_build(app)
    if build is None:
        print("  SKIP:", why)
        continue
    versions = list(pages(f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=5"))
    v = versions[0]
    vid, state = v["id"], v["attributes"]["appStoreState"]
    created = False
    print("  version", v["attributes"]["versionString"], state)
    if state in ("IN_REVIEW", "PROCESSING_FOR_APP_STORE", "PENDING_APPLE_RELEASE"):
        print("  SKIP: not touching a version in", state)
        continue
    if state == "WAITING_FOR_REVIEW":
        st, bd = api("GET", f"/v1/appStoreVersions/{vid}/build", quiet=True)
        cur = (bd or {}).get("data")
        if cur and cur["id"] == build["id"]:
            print("  already on this build")
            continue
        subs = [s for s in pages(f"/v1/apps/{app}/reviewSubmissions") if s["attributes"]["state"] == "WAITING_FOR_REVIEW"]
        for s in subs:
            st, _ = api("PATCH", f"/v1/reviewSubmissions/{s['id']}", {"data": {"type": "reviewSubmissions", "id": s["id"], "attributes": {"canceled": True}}})
            print("  cancel submission", s["id"], st)
        for _ in range(30):
            time.sleep(6)
            vs = list(pages(f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=1"))[0]
            state = vs["attributes"]["appStoreState"]
            if state != "WAITING_FOR_REVIEW":
                break
        print("  version state now", state)
        if state == "WAITING_FOR_REVIEW":
            print("  STOP: could not take it out of review")
            continue
    elif state in ("READY_FOR_SALE", "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "PENDING_DEVELOPER_RELEASE"):
        nv = NEXT_VERSION.get(name)
        if not nv:
            print("  SKIP: no next version planned")
            continue
        old = v
        st, d = api("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions", "attributes": {
            "platform": "IOS", "versionString": nv, "releaseType": old["attributes"].get("releaseType") or "AFTER_APPROVAL"},
            "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})
        print("  create version", nv, st)
        if st not in (200, 201):
            continue
        vid = d["data"]["id"]
        created = True
        time.sleep(5)
    loc = en_loc(vid)
    if loc is None:
        print("  STOP: no en-US localisation on the new version")
        continue
    a = loc["attributes"]
    desc = fix_description(name, a.get("description") or "")
    attrs = {"description": desc}
    if created and name in WHATS_NEW:
        attrs["whatsNew"] = WHATS_NEW[name]
    st, _ = api("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": attrs}})
    print("  description", len(desc), "chars, status", st, "| whatsNew" if "whatsNew" in attrs else "")
    for k in ("keywords", "supportUrl", "marketingUrl", "promotionalText"):
        print("   ", k, "set" if a.get(k) else "MISSING")
    shots = [(s["attributes"]["screenshotDisplayType"], len(list(pages(f"/v1/appScreenshotSets/{s['id']}/appScreenshots")))) for s in pages(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")]
    print("  screenshots", shots)
    if not shots:
        print("  STOP: no screenshots on this version, not submitting")
        continue
    st, _ = api("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": build["id"]}})
    print("  attach build", build["attributes"]["version"], st)
    if st not in (200, 204):
        continue
    submit(app, vid)
    vs = list(pages(f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=1"))[0]
    print("  final", vs["attributes"]["versionString"], vs["attributes"]["appStoreState"])
