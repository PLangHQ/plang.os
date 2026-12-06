#!/usr/bin/env python3
"""con.py <timeout> <wait-for-regex> [text to send first]: talk to the guest's serial console; prints what came.
RIG (default ~/vmrig) holds serial.sock. Run as: python3 -I con.py ..."""
import os, re, socket, sys, time

rig = os.environ.get("RIG", os.path.expanduser("~/vmrig"))
timeout, want = float(sys.argv[1]), sys.argv[2]
s = socket.socket(socket.AF_UNIX)
s.connect(rig + "/serial.sock")
s.settimeout(1)
if len(sys.argv) > 3:
    for ch in sys.argv[3].encode() + b"\r":
        s.send(bytes([ch]))
        time.sleep(0.004)
strip = lambda t: re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\r", "", t)
got, end = "", time.time() + timeout
while time.time() < end:
    try:
        got += s.recv(65536).decode("utf-8", "replace")
    except socket.timeout:
        pass
    clean = strip(got)
    if re.search(want, clean.split("\n", 1)[-1] if len(sys.argv) > 3 else clean):
        break
else:
    print("[con: timed out]")
print(strip(got)[-3000:])
