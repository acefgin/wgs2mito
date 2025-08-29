#!/usr/bin/env python3
import argparse, json, os, sys, time
import requests
from google.oauth2.credentials import Credentials
from googleapiclient.discovery import build
from googleapiclient.http import MediaFileUpload
from google.auth.transport.requests import Request

# Least-privilege scope to create/manage files you upload with this app
SCOPES = ["https://www.googleapis.com/auth/drive.file"]

# OAuth 2.0 Device Flow endpoints
DEVICE_AUTH_URL = "https://oauth2.googleapis.com/device/code"
TOKEN_URL = "https://oauth2.googleapis.com/token"

def load_client_info(path):
    """Load Desktop OAuth client (client_secret.json). Must contain top-level 'installed' block."""
    data = json.load(open(path))
    info = data.get("installed") or data.get("web")
    if not info or "client_id" not in info:
        print("ERROR: Provide a Desktop OAuth client 'client_secret.json' (with top-level 'installed').", file=sys.stderr)
        sys.exit(2)
    return info["client_id"], info.get("client_secret", "")

def device_authorize(client_id, scope_list):
    """Start device flow; returns dict with device_code, user_code, verification_url, interval, expires_in."""
    r = requests.post(DEVICE_AUTH_URL, data={"client_id": client_id, "scope": " ".join(scope_list)})
    r.raise_for_status()
    return r.json()

def device_poll_token(client_id, client_secret, device_code, interval):
    """Poll token endpoint until user authorizes or an error occurs."""
    while True:
        r = requests.post(TOKEN_URL, data={
            "client_id": client_id,
            "client_secret": client_secret,
            "device_code": device_code,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        })
        if r.status_code == 200:
            return r.json()
        data = r.json()
        err = data.get("error")
        if err in ("authorization_pending", "slow_down"):
            time.sleep((interval or 5) + (5 if err == "slow_down" else 0))
            continue
        raise RuntimeError(f"Token error: {data}")

def save_token(token_path, token_json, scopes):
    """Write a google-auth compatible token.json for future runs/refresh."""
    data = {
        "token": token_json["access_token"],
        "refresh_token": token_json.get("refresh_token"),
        "token_uri": TOKEN_URL,
        "client_id": token_json["client_id"],
        "client_secret": token_json.get("client_secret", ""),
        "scopes": scopes,
    }
    with open(token_path, "w") as f:
        json.dump(data, f)

def load_creds(token_path, scopes):
    d = json.load(open(token_path))
    return Credentials.from_authorized_user_info(d, scopes)

def main():
    ap = argparse.ArgumentParser(description="Upload to Google Drive via OAuth Device Flow (user account).")
    ap.add_argument("--client-secret", default="client_secret.json", help="Desktop OAuth client JSON from Cloud Console")
    ap.add_argument("--file", required=True, help="Local file to upload")
    ap.add_argument("--parent", help="Optional folder ID to upload into")
    ap.add_argument("--shared-drive", action="store_true", help="Set if parent folder is in a Shared Drive")
    ap.add_argument("--token", default="token.json", help="Path to cached user token")
    args = ap.parse_args()

    if not os.path.exists(args.file):
        print(f"File not found: {args.file}", file=sys.stderr)
        sys.exit(1)

    # First-time auth: run device flow and cache token
    if not os.path.exists(args.token):
        client_id, client_secret = load_client_info(args.client_secret)
        info = device_authorize(client_id, SCOPES)
        print("\n=== OAuth Device Authorization ===")
        print(f"1) Visit: {info['verification_url']}")
        print(f"2) Enter code: {info['user_code']}\n")
        print("Waiting for approval...")
        token = device_poll_token(client_id, client_secret, info["device_code"], info.get("interval", 5))
        token["client_id"] = client_id
        token["client_secret"] = client_secret
        save_token(args.token, token, SCOPES)

    # Load/refresh creds from cached token
    creds = load_creds(args.token, SCOPES)
    if not creds.valid and creds.refresh_token:
        creds.refresh(Request())

    drive = build("drive", "v3", credentials=creds, cache_discovery=False)

    metadata = {"name": os.path.basename(args.file)}
    if args.parent:
        metadata["parents"] = [args.parent]
    media = MediaFileUpload(args.file, resumable=True)

    res = drive.files().create(
        body=metadata,
        media_body=media,
        fields="id,name,webViewLink,parents,driveId",
        supportsAllDrives=args.shared_drive
    ).execute()

    print("Uploaded ✔")
    print(res)

if __name__ == "__main__":
    main()
