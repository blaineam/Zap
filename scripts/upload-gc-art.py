#!/usr/bin/env python3
"""Replace every Game Center badge image (leaderboards + achievements) on the
LIVE Zap app with the upright art in AppStore/gamecenter-images/<vendorId>.png,
via the ASC API's 3-step image upload (reserve → PUT → commit).

Game Center images are App Store Connect metadata — independent of the app
binary — so this is what actually fixes the artwork for players; it does not
require an app release.

Env: ASC_API_ISSUER_ID + ASC_API_KEY_ID (defaults to the F6GCKDJQ47 key) and
the matching ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8.
Dry-run by default; pass --apply to mutate the live app.
"""
import base64, json, os, sys, time, urllib.request, urllib.error

BASE = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "com.blainemiller.zap"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ART = os.path.join(ROOT, "AppStore", "gamecenter-images")


def make_jwt():
    iss = os.environ.get("ASC_API_ISSUER_ID")
    kid = os.environ.get("ASC_API_KEY_ID", "F6GCKDJQ47")
    if not iss:
        sys.exit("Set ASC_API_ISSUER_ID (and ASC_API_KEY_ID if not F6GCKDJQ47).")
    keypath = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{kid}.p8")
    if not os.path.exists(keypath):
        sys.exit(f"Missing key: {keypath}")
    from cryptography.hazmat.primitives.serialization import load_pem_private_key
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

    def b64(b): return base64.urlsafe_b64encode(b).rstrip(b"=")
    key = load_pem_private_key(open(keypath, "rb").read(), password=None)
    now = int(time.time())
    header = {"alg": "ES256", "kid": kid, "typ": "JWT"}
    payload = {"iss": iss, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}
    seg = b64(json.dumps(header).encode()) + b"." + b64(json.dumps(payload).encode())
    der = key.sign(seg, ec.ECDSA(hashes.SHA256()))
    r, s = decode_dss_signature(der)
    return (seg + b"." + b64(r.to_bytes(32, "big") + s.to_bytes(32, "big"))).decode()


def api(token, path, method="GET", body=None):
    url = path if path.startswith("http") else BASE + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": "Bearer " + token,
                                          "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            b = r.read()
            return json.loads(b) if b else {}
    except urllib.error.HTTPError as e:
        print(f"  ! {method} {path.split(BASE)[-1]} -> {e.code}: {e.read().decode()[:240]}")
        return None


def raw(token, method, url, data=None, headers=None, auth=True):
    h = {"Authorization": "Bearer " + token} if auth else {}
    for k, v in (headers or {}).items():
        h[k] = v
    req = urllib.request.Request(url, data=data, method=method, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.read()
    except urllib.error.HTTPError as e:
        if e.code in (200, 201, 204):
            return b""
        print("  ! ", method, "->", e.code, e.read().decode()[:200])
        return None


# (kind label, GC-detail relationship, localizations type, image type, image-rel name)
KINDS = [
    ("leaderboard", "gameCenterLeaderboards",
     "gameCenterLeaderboardLocalizations", "gameCenterLeaderboardImages",
     "gameCenterLeaderboardImage", "gameCenterLeaderboardLocalization"),
    ("achievement", "gameCenterAchievements",
     "gameCenterAchievementLocalizations", "gameCenterAchievementImages",
     "gameCenterAchievementImage", "gameCenterAchievementLocalization"),
]


def replace_image(token, image_type, loc_type, img_rel, loc_rel, item_type, item_id, vid, png, apply):
    # find en-US localization (else first)
    locs = api(token, f"/v1/{item_type}/{item_id}/localizations?limit=20&fields[{loc_type}]=locale")
    loc_id = None
    for li in (locs or {}).get("data", []):
        if li["attributes"].get("locale") == "en-US":
            loc_id = li["id"]; break
    if not loc_id and (locs or {}).get("data"):
        loc_id = locs["data"][0]["id"]
    if not loc_id:
        print("  no localization:", vid); return False
    if not apply:
        print(f"  would replace: {vid}  ({os.path.basename(png)})"); return True
    # delete existing image
    ex = api(token, f"/v1/{loc_type}/{loc_id}/{img_rel}")
    if ex and ex.get("data"):
        raw(token, "DELETE", f"{BASE}/v1/{image_type}/{ex['data']['id']}")
    # reserve
    data = open(png, "rb").read()
    body = {"data": {"type": image_type,
                     "attributes": {"fileName": f"{vid}.png", "fileSize": len(data)},
                     "relationships": {loc_rel: {"data": {"type": loc_type, "id": loc_id}}}}}
    rec = api(token, f"/v1/{image_type}", "POST", body)
    if not rec:
        print("  reserve FAIL:", vid); return False
    img_id = rec["data"]["id"]
    for op in rec["data"]["attributes"].get("uploadOperations", []):
        hdrs = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        seg = data[op.get("offset", 0): op.get("offset", 0) + op.get("length", len(data))]
        if raw(token, op["method"], op["url"], data=seg, headers=hdrs, auth=False) is None:
            print("  PUT FAIL:", vid); return False
    done = api(token, f"/v1/{image_type}/{img_id}", "PATCH",
               {"data": {"type": image_type, "id": img_id, "attributes": {"uploaded": True}}})
    print(("  replaced:" if done else "  commit FAIL:"), vid)
    return bool(done)


def main():
    apply = "--apply" in sys.argv
    token = make_jwt()
    apps = api(token, f"/v1/apps?filter[bundleId]={BUNDLE_ID}&fields[apps]=name,bundleId")
    if not apps or not apps.get("data"):
        sys.exit(f"App not found for bundle {BUNDLE_ID}")
    app_id = apps["data"][0]["id"]
    print(f"App {app_id} ({apps['data'][0]['attributes'].get('name')}) — {'APPLYING' if apply else 'DRY RUN'}")
    gc = api(token, f"/v1/apps/{app_id}/gameCenterDetail")
    if not gc or not gc.get("data"):
        sys.exit("No Game Center detail on this app.")
    gcid = gc["data"]["id"]

    total, ok = 0, 0
    for label, rel, loc_type, image_type, img_rel, loc_rel in KINDS:
        items = api(token, f"/v1/gameCenterDetails/{gcid}/{rel}?limit=200&fields[{rel}]=vendorIdentifier")
        print(f"== {label}s ==")
        for it in (items or {}).get("data", []):
            vid = it["attributes"]["vendorIdentifier"]
            png = os.path.join(ART, f"{vid}.png")
            if not os.path.exists(png):
                print("  skip (no art):", vid); continue
            total += 1
            if replace_image(token, image_type, loc_type, img_rel, loc_rel, rel, it["id"], vid, png, apply):
                ok += 1
    print(f"\n{ok}/{total} {'replaced' if apply else 'ready'}.")
    if not apply:
        print("Re-run with --apply to push to the live app.")


if __name__ == "__main__":
    main()
