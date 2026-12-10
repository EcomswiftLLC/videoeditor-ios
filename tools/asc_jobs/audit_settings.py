"""Read-only: the App Store Connect settings App Review depends on, one AUDIT line per iOS app.

Prints no contact details (the repository and its logs are public).
"""
import json

from asc import api, pages

APPS = {"aperta": "6836010352", "folia": "6836099515", "shrinkly": "6836742081", "fluxa": "6836751803", "lustra": "6839164457",
        "clarivo": "6839258428", "kelvara": "6840665113", "montara": "6840748277", "animator": "6836546948", "careerkit": "6835751843"}


def get(path):
    status, data = api("GET", path, quiet=True)
    return data if status < 300 else {"error": status, "detail": [e.get("detail") for e in (data or {}).get("errors", [])]}


def attrs(x):
    d = x.get("data") if isinstance(x, dict) else None
    return d.get("attributes") if isinstance(d, dict) else x


for name, app in APPS.items():
    out = {"app": name}
    out["appAttrs"] = attrs(get(f"/v1/apps/{app}?fields[apps]=bundleId,primaryLocale,contentRightsDeclaration"))
    out["infos"] = []
    for info in pages(f"/v1/apps/{app}/appInfos"):
        i = {"state": info["attributes"].get("state") or info["attributes"].get("appStoreState"),
             "ageRating": info["attributes"].get("appStoreAgeRating")}
        age = attrs(get(f"/v1/appInfos/{info['id']}/ageRatingDeclaration"))
        i["declaration"] = age
        for rel in ("primaryCategory", "secondaryCategory"):
            d = get(f"/v1/appInfos/{info['id']}/{rel}").get("data")
            i[rel] = d["id"] if d else None
        i["locs"] = [{k: l["attributes"].get(k) for k in ("locale", "name", "subtitle", "privacyPolicyUrl")}
                     for l in pages(f"/v1/appInfos/{info['id']}/appInfoLocalizations")]
        out["infos"].append(i)
    versions = get(f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=2")["data"]
    v = versions[0]
    out["version"] = {k: v["attributes"].get(k) for k in ("versionString", "appStoreState", "releaseType", "copyright", "usesIdfa")}
    out["locs"] = []
    for l in pages(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations"):
        a = l["attributes"]
        entry = {k: a.get(k) for k in ("locale", "supportUrl", "marketingUrl", "keywords", "promotionalText")}
        entry["descriptionLength"] = len(a.get("description") or "")
        entry["description"] = a.get("description")
        entry["sets"] = {s["attributes"]["screenshotDisplayType"]: len(list(pages(f"/v1/appScreenshotSets/{s['id']}/appScreenshots")))
                         for s in pages(f"/v1/appStoreVersionLocalizations/{l['id']}/appScreenshotSets")}
        out["locs"].append(entry)
    b = get(f"/v1/appStoreVersions/{v['id']}/build?fields[builds]=version,processingState,usesNonExemptEncryption,minOsVersion")
    out["build"] = attrs(b) if b.get("data") else None
    detail = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail?fields[appStoreReviewDetails]=notes,demoAccountRequired")
    d = attrs(detail) or {}
    out["review"] = {"notesLength": len(d.get("notes") or ""), "demoAccountRequired": d.get("demoAccountRequired"), "notes": d.get("notes")}
    avail = get(f"/v1/apps/{app}/appAvailabilityV2")
    if avail.get("data"):
        terr = list(pages(f"/v2/appAvailabilities/{avail['data']['id']}/territoryAvailabilities?limit=200&include=territory"))
        on = [t for t in terr if t["attributes"].get("available")]
        china = [t for t in on if (t.get("relationships", {}).get("territory", {}).get("data") or {}).get("id") == "CHN"]
        out["availability"] = {"territories": len(on), "chinaMainland": bool(china)}
    else:
        out["availability"] = avail
    price = get(f"/v1/apps/{app}/appPriceSchedule")
    out["priceScheduleSet"] = bool(price.get("data"))
    print("AUDIT " + json.dumps(out, separators=(",", ":")))
