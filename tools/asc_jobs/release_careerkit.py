"""Releases CareerKit 1.0 (PENDING_DEVELOPER_RELEASE) on the owner's explicit order."""
from asc import api, pages

APP = "6835751843"
v = list(pages(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=1"))[0]
print("version", v["attributes"]["versionString"], v["attributes"]["appStoreState"])
if v["attributes"]["appStoreState"] != "PENDING_DEVELOPER_RELEASE":
    print("not pending release, nothing done")
else:
    st, d = api("POST", "/v1/appStoreVersionReleaseRequests", {"data": {"type": "appStoreVersionReleaseRequests", "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
    print("release request", st)
    v = list(pages(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=1"))[0]
    print("now", v["attributes"]["appStoreState"])
