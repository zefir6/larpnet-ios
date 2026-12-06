#!/usr/bin/env python3
"""Submit a main-branch Xcode Cloud build for App Store review, released automatically on approval.

Run by .github/workflows/appstore.yml. The flow:

  1. Wait until App Store Connect has finished processing the build (version + build number).
  2. Find the editable App Store version, or create one. Set its version string and releaseType
     AFTER_APPROVAL. If an older submission is waiting for or in review, cancel it first, so the
     newest main build replaces it.
  3. Attach the build. Copy TestFlight/WhatToTest.<locale>.txt into each localization's
     "What's New".
  4. Create a review submission with that version and submit it.

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY (.p8 contents). The key needs the App
Manager role.

Usage: asc_submit.py --build-number 123 [--version 1.71] [--dry-run]
--dry-run only sends GET requests and prints what it would change.
"""

import argparse
import os
import re
import sys
import time
from pathlib import Path

import jwt
import requests

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "pl.larpnet.ios"
ROOT = Path(__file__).resolve().parent.parent

EDITABLE_STATES = {
    "PREPARE_FOR_SUBMISSION",
    "DEVELOPER_REJECTED",
    "REJECTED",
    "METADATA_REJECTED",
    "INVALID_BINARY",
    "READY_FOR_REVIEW",
}
IN_REVIEW_STATES = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
# Approved but not yet live. AFTER_APPROVAL releases these on their own within a few hours.
PENDING_RELEASE_STATES = {
    "PENDING_APPLE_RELEASE",
    "PENDING_DEVELOPER_RELEASE",
    "PROCESSING_FOR_DISTRIBUTION",
    "ACCEPTED",
}
OPEN_SUBMISSION_STATES = "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING"

DRY_RUN = False


def log(msg):
    print(msg, flush=True)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write(f"- {msg}\n")


def fail(msg):
    log(f"❌ {msg}")
    sys.exit(1)


def token():
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"},
        os.environ["ASC_PRIVATE_KEY"],
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def call(method, path, params=None, body=None):
    if method != "GET" and DRY_RUN:
        log(f"[dry-run] would {method} {path}")
        return {"data": {"id": "dry-run", "attributes": {}}}
    r = requests.request(
        method,
        API + path,
        params=params,
        json=body,
        headers={"Authorization": f"Bearer {token()}"},
        timeout=60,
    )
    if r.status_code >= 400:
        fail(f"{method} {path} -> HTTP {r.status_code}: {r.text[:2000]}")
    return r.json() if r.content else {}


def version_state(v):
    a = v["attributes"]
    return a.get("appVersionState") or a.get("appStoreState")


def vtuple(s):
    return tuple(int(x) for x in re.findall(r"\d+", s))


def project_version():
    versions = set(re.findall(r'^\s*MARKETING_VERSION:\s*"([^"]+)"', (ROOT / "project.yml").read_text(), re.M))
    if len(versions) != 1:
        fail(f"expected one MARKETING_VERSION in project.yml, found {sorted(versions)}")
    return versions.pop()


def store_text(text):
    """App Store Connect refuses characters outside the Basic Multilingual Plane (emoji such as
    the lock) in "What's New" with HTTP 409 INVALID_CHARACTERS, though TestFlight accepts them.
    Drop them, and the space left before them, so the TestFlight notes can keep their emoji."""
    text = re.sub(r" ?[\U00010000-\U0010FFFF]", "", text)
    return re.sub(r"[\uFE0F\u200D]", "", text)


def release_notes():
    notes = {}
    for f in sorted((ROOT / "TestFlight").glob("WhatToTest.*.txt")):
        notes[f.name[len("WhatToTest."):-len(".txt")]] = store_text(f.read_text(encoding="utf-8").strip())
    if "en-US" not in notes:
        fail("TestFlight/WhatToTest.en-US.txt is missing")
    return notes


def wait_for_build(app_id, version, build_number, timeout_min):
    deadline = time.time() + timeout_min * 60
    while True:
        data = call(
            "GET",
            "/v1/builds",
            {"filter[app]": app_id, "filter[version]": build_number, "filter[preReleaseVersion.version]": version},
        )["data"]
        if data:
            build = data[0]
            state = build["attributes"]["processingState"]
            if state == "VALID":
                log(f"Build {version} ({build_number}) is processed: {build['id']}")
                return build
            if state in ("FAILED", "INVALID"):
                fail(f"build {version} ({build_number}) processing state is {state}")
            log(f"Build {version} ({build_number}) is {state}, waiting...")
        else:
            log(f"Build {version} ({build_number}) is not in App Store Connect yet, waiting...")
        if time.time() > deadline:
            fail(f"build {version} ({build_number}) not ready after {timeout_min} minutes")
        time.sleep(60)


def cancel_open_submissions(app_id, keep_drafts=True):
    """Cancel submissions waiting for or in review. Return the draft or rejected submission, if any."""
    subs = call(
        "GET",
        "/v1/reviewSubmissions",
        {"filter[app]": app_id, "filter[platform]": "IOS", "filter[state]": OPEN_SUBMISSION_STATES},
    )["data"]
    reusable = None
    for s in subs:
        state = s["attributes"]["state"]
        if state in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
            log(f"Cancelling review submission {s['id']} ({state}) so the new build replaces it")
            call("PATCH", f"/v1/reviewSubmissions/{s['id']}",
                 body={"data": {"type": "reviewSubmissions", "id": s["id"], "attributes": {"canceled": True}}})
            wait_until_cancelled(s["id"])
        elif state == "CANCELING":
            wait_until_cancelled(s["id"])
        elif keep_drafts:
            reusable = s
    return reusable


def wait_until_cancelled(sub_id):
    if DRY_RUN:
        return
    for _ in range(30):
        state = call("GET", f"/v1/reviewSubmissions/{sub_id}")["data"]["attributes"]["state"]
        if state not in ("CANCELING", "WAITING_FOR_REVIEW", "IN_REVIEW"):
            log(f"Submission {sub_id} is now {state}")
            return
        time.sleep(20)
    fail(f"review submission {sub_id} did not finish cancelling within 10 minutes")


def find_or_create_version(app_id, version):
    versions = call(
        "GET", f"/v1/apps/{app_id}/appStoreVersions", {"filter[platform]": "IOS", "limit": 20}
    )["data"]
    for v in versions:
        state = version_state(v)
        vs = v["attributes"]["versionString"]
        if state in PENDING_RELEASE_STATES:
            fail(f"App Store version {vs} is approved and {state}; wait for it to go live, then re-run")
        if state == "READY_FOR_DISTRIBUTION" and vtuple(vs) >= vtuple(version):
            fail(f"version {vs} is already live on the App Store; bump MARKETING_VERSION past it")

    in_review = [v for v in versions if version_state(v) in IN_REVIEW_STATES]
    editable = [v for v in versions if version_state(v) in EDITABLE_STATES]
    return in_review, editable


def main():
    global DRY_RUN
    p = argparse.ArgumentParser()
    p.add_argument("--build-number", required=True)
    p.add_argument("--version", help="defaults to MARKETING_VERSION from project.yml")
    p.add_argument("--timeout-min", type=int, default=60)
    p.add_argument("--dry-run", action="store_true")
    args = p.parse_args()
    DRY_RUN = args.dry_run

    version = args.version or project_version()
    notes = release_notes()
    log(f"{'[dry-run] ' if DRY_RUN else ''}Submitting Larpnet {version} ({args.build_number}) for App Store review")

    apps = call("GET", "/v1/apps", {"filter[bundleId]": BUNDLE_ID})["data"]
    if not apps:
        fail(f"no app with bundle ID {BUNDLE_ID}")
    app_id = apps[0]["id"]

    build = wait_for_build(app_id, version, args.build_number, args.timeout_min)

    in_review, editable = find_or_create_version(app_id, version)
    if in_review:
        # An older main build is waiting for review. Cancelling puts its version back into an
        # editable state (DEVELOPER_REJECTED), so it can be reused below.
        cancel_open_submissions(app_id, keep_drafts=False)
        in_review, editable = find_or_create_version(app_id, version)
        if in_review and not DRY_RUN:
            fail("version still in review after cancelling its submission")
        if DRY_RUN:
            editable = editable or in_review

    attrs = {"releaseType": "AFTER_APPROVAL"}
    if editable:
        asv = editable[0]
        current = asv["attributes"]["versionString"]
        if current != version:
            if vtuple(version) < vtuple(current):
                fail(f"editable App Store version is {current}, newer than {version}; not going backwards")
            attrs["versionString"] = version
        log(f"Using App Store version {asv['id']} ({current}, {version_state(asv)}) -> {version}")
        call("PATCH", f"/v1/appStoreVersions/{asv['id']}",
             body={"data": {"type": "appStoreVersions", "id": asv["id"], "attributes": attrs}})
        asv_id = asv["id"]
    else:
        log(f"Creating App Store version {version}")
        asv_id = call("POST", "/v1/appStoreVersions", body={"data": {
            "type": "appStoreVersions",
            "attributes": {"platform": "IOS", "versionString": version, **attrs},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
        }})["data"]["id"]

    log(f"Attaching build {args.build_number} ({build['id']})")
    call("PATCH", f"/v1/appStoreVersions/{asv_id}/relationships/build",
         body={"data": {"type": "builds", "id": build["id"]}})

    if asv_id != "dry-run":
        locs = call("GET", f"/v1/appStoreVersions/{asv_id}/appStoreVersionLocalizations")["data"]
        for loc in locs:
            locale = loc["attributes"]["locale"]
            text = notes.get(locale) or notes.get(locale.split("-")[0]) or notes["en-US"]
            log(f"What's New for {locale}: {text.splitlines()[0]}")
            call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}",
                 body={"data": {"type": "appStoreVersionLocalizations", "id": loc["id"],
                                "attributes": {"whatsNew": text}}})

    sub = cancel_open_submissions(app_id, keep_drafts=True)
    if sub:
        sub_id = sub["id"]
        log(f"Reusing review submission {sub_id} ({sub['attributes']['state']})")
        items = call("GET", f"/v1/reviewSubmissions/{sub_id}/items", {"include": "appStoreVersion"})["data"]
        has_item = any(
            (i.get("relationships", {}).get("appStoreVersion", {}).get("data") or {}).get("id") == asv_id
            for i in items
        )
    else:
        log("Creating review submission")
        sub_id = call("POST", "/v1/reviewSubmissions", body={"data": {
            "type": "reviewSubmissions",
            "attributes": {"platform": "IOS"},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
        }})["data"]["id"]
        has_item = False

    if not has_item:
        call("POST", "/v1/reviewSubmissionItems", body={"data": {
            "type": "reviewSubmissionItems",
            "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub_id}},
                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": asv_id}},
            },
        }})

    call("PATCH", f"/v1/reviewSubmissions/{sub_id}",
         body={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}})
    log(f"✅ {'[dry-run] would submit' if DRY_RUN else 'Submitted'} Larpnet {version} ({args.build_number}) "
        "for App Store review; releases automatically after approval")


if __name__ == "__main__":
    main()
