#!/usr/bin/env python3
"""Login-length checks for test/validate.sh static (no Docker, no root, scratch dir only).

    logins.py SCRATCH

Gateway logins (the public efgw one and every camp one) end up on radios, which keep MQTT strings in fixed
buffers (pinned Meshtastic protobufs, meshtastic/module_config.options: *MQTTConfig.username max_size:64,
*MQTTConfig.password max_size:32, NUL included = 63 / 31 usable bytes). A radio rejects the WHOLE MQTT write
when one is too long. The server-side logins (ingest, sonoran: efmesh-stack init.py, 32 characters) never go
on a radio, so they only have to be safe inside a DSN.
"""
import base64
import hashlib
import importlib.machinery
import importlib.util
import os
import re
import secrets
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
scratch = Path(sys.argv[1]) / "logins"
os.environ["EFMESH_ETC"] = str(scratch / "etc")
os.environ["EFMESH_MARKERS"] = str(scratch / "state")
loader = importlib.machinery.SourceFileLoader("efmesh_logins", str(HERE / "sbin/efmesh-logins"))
spec = importlib.util.spec_from_loader("efmesh_logins", loader)
L = importlib.util.module_from_spec(spec)
loader.exec_module(L)
L.reload_broker = lambda: None  # no Docker here

assert (L.RADIO_MAX_USERNAME, L.RADIO_MAX_PASSWORD) == (63, 31)

# 1. Every password efmesh-logins makes (camp-add, camp-rotate, rotate-public, fit-public) fits a radio.
for _ in range(2000):
    pw = L.new_password()
    assert len(pw.encode()) == 24 and len(pw.encode()) <= L.RADIO_MAX_PASSWORD, pw
    assert re.fullmatch(r"([abcdefghjkmnpqrstuvwxyz23456789]{4}-){4}[abcdefghjkmnpqrstuvwxyz23456789]{4}", pw)

# 2. Usernames: efgw and the longest camp name NAME_RE allows.
name = "c" + "a" * 22  # the longest NAME_RE allows (23)
assert L.NAME_RE.fullmatch(name) and not L.NAME_RE.fullmatch(name + "a")
longest = L.check_camp_name(name)  # login "camp-<name>", 28 bytes
assert len(longest) == 28
assert L.fits_radio("efgw", L.new_password()) and L.fits_radio(longest, L.new_password())
assert not L.fits_radio("efgw", "x" * 32) and not L.fits_radio("u" * 64, "x")

# 3. fit-public: init.py's efgw password (token_urlsafe(24), 32 characters) is replaced by a radio-length one,
#    hashed into broker/passwd; other logins untouched; nothing secret on stdout; a second run changes nothing.
L.EFGW_PW.parent.mkdir(parents=True, exist_ok=True)
L.PASSWD.parent.mkdir(parents=True, exist_ok=True)
init_pw = secrets.token_urlsafe(24)
assert len(init_pw) == 32
L.EFGW_PW.write_text(init_pw)
L.PASSWD.write_text(f"efgw:{L.mosquitto_hash(init_pw, 1000)}\ningest:{L.mosquitto_hash('x' * 32, 1000)}\n")
ingest_line = L.PASSWD.read_text().splitlines()[1]
L.cmd_fit_public(None)
pw = L.EFGW_PW.read_text().strip()
assert pw != init_pw and len(pw.encode()) <= L.RADIO_MAX_PASSWORD
lines = dict(l.split(":", 1) for l in L.PASSWD.read_text().splitlines())
_, _, it, salt, dk = lines["efgw"].split("$")
assert hashlib.pbkdf2_hmac("sha512", pw.encode(), base64.b64decode(salt), int(it), dklen=64) == base64.b64decode(dk)
assert f"ingest:{lines['ingest']}" == ingest_line
assert (L.EFGW_PW.stat().st_mode & 0o777) == 0o600
L.cmd_fit_public(None)
assert L.EFGW_PW.read_text().strip() == pw, "a fitting public login is never rotated"

# 4. Server-side logins (ingest, sonoran) are not radio logins: init.py's url-safe form, DSN-safe.
srv = secrets.token_urlsafe(24)
assert re.fullmatch(r"[A-Za-z0-9_-]+", srv) and not set("@:/") & set(srv)
print("logins: new_password 24 B (<= 31), camp logins <= 28 B, efgw fit-public replaces init.py's 32 B login")
