#!/usr/bin/env python3
"""Upload iPad 13" App Store screenshots to the editable App Store version.

AppStore/screenshots/ipad/<locale>/*.png (sorted by name) replace that locale's
APP_IPAD_PRO_3GEN_129 screenshot set. iPhone sets are not touched.

The target is the version in an editable state; if there is none, --create-version makes one
for MARKETING_VERSION (asc_submit.py later reuses it). --dry-run only reads and prints.

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY (.p8 contents).
"""
import argparse
import hashlib
import pathlib
import sys

import requests

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import asc_submit as asc  # noqa: E402  (reuses token(), call(), version helpers)

DISPLAY_TYPE = "APP_IPAD_PRO_3GEN_129"
SHOTS = asc.ROOT / "AppStore" / "screenshots" / "ipad"


def upload(set_id, path):
    data = path.read_bytes()
    shot = asc.call("POST", "/v1/appScreenshots", body={"data": {
        "type": "appScreenshots",
        "attributes": {"fileName": path.name, "fileSize": len(data)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}},
    }})["data"]
    for op in shot["attributes"]["uploadOperations"]:
        chunk = data[op["offset"]:op["offset"] + op["length"]]
        headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        r = requests.request(op["method"], op["url"], data=chunk, headers=headers, timeout=120)
        if r.status_code >= 400:
            asc.fail(f"upload of {path.name} -> HTTP {r.status_code}: {r.text[:500]}")
    asc.call("PATCH", f"/v1/appScreenshots/{shot['id']}", body={"data": {
        "type": "appScreenshots", "id": shot["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()},
    }})
    asc.log(f"  uploaded {path.name}")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--dry-run", action="store_true")
    p.add_argument("--create-version", action="store_true")
    args = p.parse_args()
    asc.DRY_RUN = args.dry_run

    app_id = asc.call("GET", "/v1/apps", {"filter[bundleId]": asc.BUNDLE_ID})["data"][0]["id"]
    versions = asc.call("GET", f"/v1/apps/{app_id}/appStoreVersions",
                        {"filter[platform]": "IOS", "limit": 10})["data"]
    for v in versions:
        asc.log(f"version {v['attributes']['versionString']}: {asc.version_state(v)}")
    editable = [v for v in versions if asc.version_state(v) in asc.EDITABLE_STATES]
    if editable:
        asv_id = editable[0]["id"]
        asc.log(f"Target: editable version {editable[0]['attributes']['versionString']}")
    elif args.create_version:
        version = asc.project_version()
        asc.log(f"Creating App Store version {version}")
        asv_id = asc.call("POST", "/v1/appStoreVersions", body={"data": {
            "type": "appStoreVersions",
            "attributes": {"platform": "IOS", "versionString": version, "releaseType": "AFTER_APPROVAL"},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
        }})["data"]["id"]
    else:
        asc.fail("no editable App Store version; re-run with --create-version")
    if asv_id == "dry-run":
        return

    locs = {l["attributes"]["locale"]: l["id"] for l in
            asc.call("GET", f"/v1/appStoreVersions/{asv_id}/appStoreVersionLocalizations")["data"]}
    asc.log(f"Localizations: {sorted(locs)}")
    for locale_dir in sorted(d for d in SHOTS.iterdir() if d.is_dir()):
        locale = locale_dir.name
        if locale not in locs:
            asc.log(f"⚠️ no {locale} localization on this version; skipped")
            continue
        sets = asc.call("GET", f"/v1/appStoreVersionLocalizations/{locs[locale]}/appScreenshotSets",
                        {"filter[screenshotDisplayType]": DISPLAY_TYPE})["data"]
        if sets:
            set_id = sets[0]["id"]
            old = asc.call("GET", f"/v1/appScreenshotSets/{set_id}/appScreenshots")["data"]
            asc.log(f"{locale}: replacing {len(old)} existing iPad screenshots")
            for s in old:
                asc.call("DELETE", f"/v1/appScreenshots/{s['id']}")
        else:
            set_id = asc.call("POST", "/v1/appScreenshotSets", body={"data": {
                "type": "appScreenshotSets",
                "attributes": {"screenshotDisplayType": DISPLAY_TYPE},
                "relationships": {"appStoreVersionLocalization": {
                    "data": {"type": "appStoreVersionLocalizations", "id": locs[locale]}}},
            }})["data"]["id"]
            asc.log(f"{locale}: created iPad screenshot set")
        if set_id == "dry-run":
            continue
        for path in sorted(locale_dir.glob("*.png")):
            upload(set_id, path)


if __name__ == "__main__":
    main()
