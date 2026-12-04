#!/usr/bin/env python3
"""Spike S11: read Discord's mute state over its local socket.

Without credentials it only shows what the socket answers before login:
    python3 probe.py

With your own Discord application (developer portal, OAuth2 redirect http://localhost):
    DISCORD_CLIENT_ID=... DISCORD_CLIENT_SECRET=... python3 probe.py

Discord then asks once, inside the app, whether the application may connect. After that the
script prints the voice settings and every change (mute, deafen, joining or leaving a channel).
The token is kept in ~/.cache/sidestage-discord-token.json so later runs do not ask again.
"""
import json
import os
import socket
import struct
import sys
import time
import urllib.parse
import urllib.request
import uuid

REDIRECT = "http://localhost"
SCOPES = ["rpc", "identify"]
TOKEN_FILE = os.path.expanduser("~/.cache/sidestage-discord-token.json")


def connect():
    base = os.environ.get("TMPDIR", "/tmp")
    for n in range(10):
        path = os.path.join(base, f"discord-ipc-{n}")
        if os.path.exists(path):
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.connect(path)
            print(f"connected to {path}")
            return s
    sys.exit("no discord-ipc socket: is Discord running?")


def send(s, op, payload):
    data = json.dumps(payload).encode()
    s.sendall(struct.pack("<II", op, len(data)) + data)


def read_exact(s, n):
    buf = b""
    while len(buf) < n:
        chunk = s.recv(n - len(buf))
        if not chunk:
            raise EOFError("Discord closed the socket")
        buf += chunk
    return buf


def recv(s):
    op, length = struct.unpack("<II", read_exact(s, 8))
    return op, json.loads(read_exact(s, length))


def command(s, cmd, args=None, evt=None):
    nonce = str(uuid.uuid4())
    payload = {"cmd": cmd, "args": args or {}, "nonce": nonce}
    if evt:
        payload["evt"] = evt
    send(s, 1, payload)
    while True:
        op, msg = recv(s)
        if msg.get("nonce") == nonce:
            return msg
        print(f"  (other message while waiting) op={op} {json.dumps(msg)[:200]}")


def exchange(client_id, secret, fields):
    body = urllib.parse.urlencode({"client_id": client_id, "client_secret": secret, **fields}).encode()
    req = urllib.request.Request(
        "https://discord.com/api/oauth2/token", data=body,
        headers={"Content-Type": "application/x-www-form-urlencoded", "User-Agent": "sidestage-spike"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.load(r)


def short(msg):
    return json.dumps(msg)[:400]


def main():
    client_id = os.environ.get("DISCORD_CLIENT_ID")
    secret = os.environ.get("DISCORD_CLIENT_SECRET")
    s = connect()
    send(s, 0, {"v": 1, "client_id": client_id or "0"})
    op, msg = recv(s)
    print(f"handshake answer: op={op} {short(msg)}")
    if not client_id:
        print("no DISCORD_CLIENT_ID given: stopping after the handshake")
        return

    print("before login, GET_VOICE_SETTINGS:", short(command(s, "GET_VOICE_SETTINGS")))

    token = None
    if os.path.exists(TOKEN_FILE):
        saved = json.load(open(TOKEN_FILE))
        if saved.get("client_id") == client_id:
            token = saved
    if token is None:
        if not secret:
            sys.exit("DISCORD_CLIENT_SECRET is needed for the first login")
        print("asking Discord for permission: look at the Discord window and approve")
        auth = command(s, "AUTHORIZE", {"client_id": client_id, "scopes": SCOPES})
        if auth.get("evt") == "ERROR":
            sys.exit(f"AUTHORIZE refused: {short(auth)}")
        token = exchange(client_id, secret, {
            "grant_type": "authorization_code", "code": auth["data"]["code"], "redirect_uri": REDIRECT})
        token["client_id"] = client_id
        os.makedirs(os.path.dirname(TOKEN_FILE), exist_ok=True)
        with open(os.open(TOKEN_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
            json.dump(token, f)
        print(f"token saved, scopes: {token.get('scope')}, expires in {token.get('expires_in')} s")

    login = command(s, "AUTHENTICATE", {"access_token": token["access_token"]})
    if login.get("evt") == "ERROR":
        sys.exit(f"AUTHENTICATE refused (delete {TOKEN_FILE} and retry): {short(login)}")
    print("logged in as", login["data"]["user"]["username"], "scopes", login["data"].get("scopes"))

    settings = command(s, "GET_VOICE_SETTINGS")
    data = settings.get("data", {})
    print(f"voice settings: mute={data.get('mute')} deaf={data.get('deaf')}  raw: {short(settings)}")
    channel = command(s, "GET_SELECTED_VOICE_CHANNEL")
    cdata = channel.get("data")
    print("voice channel:", (cdata or {}).get("name") if cdata else "none", " raw:", short(channel)[:200])

    for evt in ("VOICE_SETTINGS_UPDATE", "VOICE_CHANNEL_SELECT", "VOICE_CONNECTION_STATUS"):
        print(f"subscribe {evt}:", short(command(s, "SUBSCRIBE", evt=evt))[:160])

    print("\nwatching: mute, unmute, deafen, join and leave a channel. Ctrl-C to stop.\n")
    while True:
        op, msg = recv(s)
        evt, d = msg.get("evt"), msg.get("data") or {}
        stamp = time.strftime("%H:%M:%S")
        if evt == "VOICE_SETTINGS_UPDATE":
            print(f"{stamp} settings  mute={d.get('mute')} deaf={d.get('deaf')}")
        elif evt == "VOICE_CHANNEL_SELECT":
            print(f"{stamp} channel   {d.get('channel_id')}")
        elif evt == "VOICE_CONNECTION_STATUS":
            print(f"{stamp} connection {d.get('state')}")
        else:
            print(f"{stamp} op={op} {short(msg)}")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
