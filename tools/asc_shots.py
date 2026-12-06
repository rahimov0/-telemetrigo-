#!/usr/bin/env python3
"""Mağaza ekran görüntülerini yükler: shots/<locale>/*.png → APP_IPHONE_67 setine (o dildeki eski setler silinir)."""
import hashlib, json, os, sys, time, glob
import requests
sys.path.insert(0, os.path.dirname(__file__))
from asc import get, post, B, H, editable_version  # noqa: E402  (asc.py içe aktarılınca main çalışmasın diye korumalı)

def delete(path):
    r = requests.delete(B + path, headers=H); print("DELETE", path, r.status_code)

def upload_locale(loc_id, files):
    for s in get(f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets")["data"]:
        delete(f"/v1/appScreenshotSets/{s['id']}")
    r = post("/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets", "attributes": {"screenshotDisplayType": "APP_IPHONE_67"},
              "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc_id}}}}})
    set_id = r.json()["data"]["id"]
    for f in files:
        data = open(f, "rb").read()
        r = post("/v1/appScreenshots", {"data": {"type": "appScreenshots", "attributes": {"fileName": os.path.basename(f), "fileSize": len(data)},
                  "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})
        sh = r.json()["data"]
        for op in sh["attributes"]["uploadOperations"]:
            part = data[op["offset"]: op["offset"] + op["length"]]
            hdr = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
            up = requests.request(op["method"], op["url"], headers=hdr, data=part); print("part", up.status_code)
        r = requests.patch(B + f"/v1/appScreenshots/{sh['id']}", headers=H, data=json.dumps({"data": {"type": "appScreenshots", "id": sh["id"],
                           "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}}))
        print("commit", os.path.basename(f), r.status_code)

v = editable_version()
locs = {l["attributes"]["locale"]: l["id"] for l in get(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]}
for loc in ("tr", "en-US"):
    files = sorted(glob.glob(f"shots/{loc}/*.png"))
    if files and loc in locs: upload_locale(locs[loc], files)
