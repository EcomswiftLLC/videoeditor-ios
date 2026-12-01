"""Attaches the newest processed build to the 1.0 version. Does NOT submit for review."""
from asc import api, pages

APP_ID = "6840748277"
versions = list(pages(f"/v1/apps/{APP_ID}/appStoreVersions?filter[platform]=IOS"))
vid = versions[0]["id"]
status, data = api("GET", f"/v1/builds?filter[app]={APP_ID}&sort=-uploadedDate&limit=5")
for b in (data or {}).get("data", []):
    a = b["attributes"]
    print("build", a.get("version"), a.get("processingState"), a.get("uploadedDate"), "expired" if a.get("expired") else "", "nonExemptEncryption=", a.get("usesNonExemptEncryption"))
builds = (data or {}).get("data", [])
newest = builds[0] if builds else None
if newest is None or newest["attributes"].get("processingState") != "VALID" or newest["attributes"].get("expired"):
    # Never fall back to an older build while the newest upload is still processing.
    state = newest["attributes"].get("processingState") if newest else "none"
    print("newest build not ready:", newest["attributes"].get("version") if newest else "-", state)
    raise SystemExit(1)
else:
    b = newest
    st, _ = api("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": b["id"]}})
    print("attached build", b["attributes"]["version"], "status", st)
