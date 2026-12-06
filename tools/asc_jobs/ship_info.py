"""Read-only: state of every iOS app (versions, attached build, review submissions, newest builds, description tail)."""
from asc import api, pages

APPS = {"Aperta": "6836010352", "CareerKit": "6835751843", "Folia": "6836099515", "Lustra": "6839164457",
        "Kelvara": "6840665113", "PhotoAnimator": "6836546948", "Clarivo": "6839258428",
        "Shrinkly": "6836742081", "Fluxa": "6836751803", "Montara": "6840748277"}
for name, app in APPS.items():
    print("\n=====", name, app)
    for v in pages(f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=5"):
        a = v["attributes"]
        st, bd = api("GET", f"/v1/appStoreVersions/{v['id']}/build", quiet=True)
        b = (bd or {}).get("data")
        print("version", a["versionString"], a["appStoreState"], a.get("releaseType"), "build", b and b["attributes"]["version"])
        loc = next((l for l in pages(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations") if l["attributes"]["locale"] == "en-US"), None)
        if loc:
            d = loc["attributes"].get("description") or ""
            print("  desc len", len(d), "| tail:", d[-160:].replace("\n", " / "))
            print("  whatsNew:", (loc["attributes"].get("whatsNew") or "-")[:120])
    for s in pages(f"/v1/apps/{app}/reviewSubmissions"):
        print("submission", s["id"], s["attributes"]["state"], s["attributes"].get("submittedDate"))
    st, d = api("GET", f"/v1/builds?filter[app]={app}&sort=-uploadedDate&limit=4", quiet=True)
    for b in (d or {}).get("data", []):
        x = b["attributes"]
        print("build", x["version"], x["processingState"], x["uploadedDate"], "expired" if x.get("expired") else "")
