"""Read-only: prints the public store listing of every iOS app that is not yet approved, one JSON line per app.

Run from CI: python tools/asc.py job tools/asc_jobs/audit_listings.py
Only store metadata is printed (name, subtitle, description, keywords, screenshots, submission states). No review contact data.
"""
import json

from asc import api, pages

APPS = ["6836742081", "6836751803", "6840748277", "6840665113", "6839258428", "6839164457", "6836010352", "6835751843", "6836099515"]

for app_id in APPS:
    out = {"app": app_id}
    infos = list(pages(f"/v1/apps/{app_id}/appInfos"))
    out["infos"] = []
    for info in infos:
        for l in pages(f"/v1/appInfos/{info['id']}/appInfoLocalizations"):
            a = l["attributes"]
            out["infos"].append({"locId": l["id"], "locale": a.get("locale"), "name": a.get("name"), "subtitle": a.get("subtitle")})
    v = list(pages(f"/v1/apps/{app_id}/appStoreVersions?filter[platform]=IOS"))[0]
    out["version"] = {"id": v["id"], "state": v["attributes"]["appStoreState"], "release": v["attributes"].get("releaseType")}
    out["locs"] = []
    for l in pages(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations"):
        a = l["attributes"]
        entry = {"locId": l["id"], "locale": a.get("locale"), "description": a.get("description"), "keywords": a.get("keywords"),
                 "promo": a.get("promotionalText"), "sets": []}
        for s in pages(f"/v1/appStoreVersionLocalizations/{l['id']}/appScreenshotSets"):
            shots = [{"file": x["attributes"].get("fileName"), "md5": x["attributes"].get("sourceFileChecksum"),
                      "url": (x["attributes"].get("imageAsset") or {}).get("templateUrl"),
                      "w": (x["attributes"].get("imageAsset") or {}).get("width"),
                      "h": (x["attributes"].get("imageAsset") or {}).get("height")}
                     for x in pages(f"/v1/appScreenshotSets/{s['id']}/appScreenshots")]
            entry["sets"].append({"id": s["id"], "type": s["attributes"]["screenshotDisplayType"], "shots": shots})
        entry["previews"] = len(list(pages(f"/v1/appStoreVersionLocalizations/{l['id']}/appPreviewSets")))
        out["locs"].append(entry)
    out["submissions"] = [(x["id"], x["attributes"]["state"], x["attributes"].get("submittedDate")) for x in pages(f"/v1/apps/{app_id}/reviewSubmissions")]
    print("AUDIT " + json.dumps(out, separators=(",", ":")))
