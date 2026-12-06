#!/usr/bin/env python3
"""App Store Connect API yardımcı: `read` mevcut kaydı out/ altına yazar, `apply` tools/asc_changes.json'daki değişiklikleri uygular."""
import json, os, sys, time
import jwt, requests

B = "https://api.appstoreconnect.apple.com"
APP_ID = "6835751945"

def headers():
    tok = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": int(time.time()), "exp": int(time.time()) + 1100, "aud": "appstoreconnect-v1"},
                     os.environ["ASC_PRIVATE_KEY"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
    return {"Authorization": "Bearer " + tok, "Content-Type": "application/json"}

H = headers()
def get(path, **params):
    r = requests.get(B + path, headers=H, params=params); r.raise_for_status(); return r.json()
def patch(path, body):
    r = requests.patch(B + path, headers=H, data=json.dumps(body)); print("PATCH", path, r.status_code, r.text[:300]); return r
def post(path, body):
    r = requests.post(B + path, headers=H, data=json.dumps(body)); print("POST", path, r.status_code, r.text[:300]); return r

def editable_version():
    vs = get(f"/v1/apps/{APP_ID}/appStoreVersions", **{"filter[platform]": "IOS", "limit": 10})["data"]
    for v in vs:
        if v["attributes"]["appStoreState"] in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "WAITING_FOR_REVIEW", "INVALID_BINARY"):
            return v
    return vs[0]

def editable_appinfo():
    infos = get(f"/v1/apps/{APP_ID}/appInfos")["data"]
    for i in infos:
        if i["attributes"].get("appStoreState") not in ("READY_FOR_SALE",):
            return i
    return infos[0]

def read():
    out = {}
    v = editable_version(); out["version"] = v
    out["versionLocalizations"] = get(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]
    try: out["reviewDetail"] = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")["data"]
    except Exception as e: out["reviewDetail"] = str(e)
    try: out["build"] = get(f"/v1/appStoreVersions/{v['id']}/build")["data"]
    except Exception as e: out["build"] = str(e)
    info = editable_appinfo(); out["appInfo"] = info
    out["appInfoLocalizations"] = get(f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]
    try: out["ageRating"] = get(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
    except Exception as e: out["ageRating"] = str(e)
    out["builds"] = get("/v1/builds", **{"filter[app]": APP_ID, "sort": "-uploadedDate", "limit": 5, "fields[builds]": "version,uploadedDate,processingState"})["data"]
    out["subs"] = []
    for loc in out["versionLocalizations"]:
        sets = get(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")["data"]
        out["subs"].append({"locale": loc["attributes"]["locale"], "sets": [s["attributes"]["screenshotDisplayType"] for s in sets]})
    json.dump(out, open("out/asc_state.json", "w"), ensure_ascii=False, indent=1)
    print(json.dumps({"state": v["attributes"]["appStoreState"], "version": v["attributes"]["versionString"]}, ensure_ascii=False))

def apply():
    ch = json.load(open("tools/asc_changes.json"))
    v = editable_version(); info = editable_appinfo()
    if "versionString" in ch and v["attributes"]["versionString"] != ch["versionString"]:
        patch(f"/v1/appStoreVersions/{v['id']}", {"data": {"type": "appStoreVersions", "id": v["id"], "attributes": {"versionString": ch["versionString"]}}})
    if "versionLocalizations" in ch:
        locs = {l["attributes"]["locale"]: l for l in get(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]}
        for loc, attrs in ch["versionLocalizations"].items():
            if loc in locs: patch(f"/v1/appStoreVersionLocalizations/{locs[loc]['id']}", {"data": {"type": "appStoreVersionLocalizations", "id": locs[loc]["id"], "attributes": attrs}})
    if "appInfoLocalizations" in ch:
        locs = {l["attributes"]["locale"]: l for l in get(f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]}
        for loc, attrs in ch["appInfoLocalizations"].items():
            if loc in locs: patch(f"/v1/appInfoLocalizations/{locs[loc]['id']}", {"data": {"type": "appInfoLocalizations", "id": locs[loc]["id"], "attributes": attrs}})
    if "reviewNotes" in ch:
        rd = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")["data"]
        patch(f"/v1/appStoreReviewDetails/{rd['id']}", {"data": {"type": "appStoreReviewDetails", "id": rd["id"], "attributes": ch["reviewNotes"]}})
    if "ageRating" in ch:
        ar = get(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
        patch(f"/v1/ageRatingDeclarations/{ar['id']}", {"data": {"type": "ageRatingDeclarations", "id": ar["id"], "attributes": ch["ageRating"]}})
    if "buildVersion" in ch:
        bs = get("/v1/builds", **{"filter[app]": APP_ID, "filter[version]": ch["buildVersion"], "limit": 1})["data"]
        if bs: patch(f"/v1/appStoreVersions/{v['id']}/relationships/build", {"data": {"type": "builds", "id": bs[0]["id"]}})
        else: print("build bulunamadı", ch["buildVersion"])
    read()

def cancel_review():
    """İncelemedeki gönderimi geri çeker (kullanıcı onayıyla)."""
    subs = get("/v1/reviewSubmissions", **{"filter[app]": APP_ID, "limit": 10})["data"]
    for s in subs:
        st = s["attributes"].get("state")
        print("submission", s["id"], st)
        if st in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"):
            patch(f"/v1/reviewSubmissions/{s['id']}", {"data": {"type": "reviewSubmissions", "id": s["id"], "attributes": {"canceled": True}}})
    time.sleep(5)
    read()

if __name__ == "__main__":
    os.makedirs("out", exist_ok=True)
    {"read": read, "apply": apply, "cancel": cancel_review}[sys.argv[1]]()
