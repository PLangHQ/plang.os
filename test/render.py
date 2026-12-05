#!/usr/bin/env python3
"""render.py <Stage-Debian.ps1> <payload> <outdir> <password-hash>

The files Stage-Debian.ps1 would put on LINSTAGE, from its own templates, with test values: fully unattended
partitioning, no WiFi. For the VM test only.
"""
import pathlib
import re
import sys

ps1, payload, out, password_hash = sys.argv[1:5]
src = pathlib.Path(ps1).read_text(encoding="utf-8").replace("\r\n", "\n")
payload, out = pathlib.Path(payload), pathlib.Path(out)


def template(name):
    return re.search(r"\$" + name + r" = @'\n(.*?)\n'@", src, re.S).group(1) + "\n"


confirm = re.search(r"\$confirmBlock = if \(\$NoConfirm\) \{\n@'\n(.*?)\n'@", src, re.S).group(1)
manifest = dict(line.split("=", 1) for line in (payload / "MANIFEST").read_text().splitlines() if "=" in line)

values = {
    "LOCALE": "is_IS.UTF-8", "LANG": "is", "COUNTRY": "IS", "XKB": "is", "VARIANT": "", "HOST": "plangtest",
    "TZ": "Atlantic/Reykjavik", "USER": "test", "HASH": password_hash, "PARTMAN_CONFIRM": confirm,
    "NEED_MIB": "7000", "WIFI": "", "SUITE": manifest["suite"],
    "PKGS": " ".join((payload / "packages.txt").read_text().split()),
}


def fill(text):
    for key, value in values.items():
        text = text.replace(f"@@{key}@@", value)
    left = re.search(r"@@[A-Z0-9_]+@@", text)
    if left:
        sys.exit(f"unfilled placeholder {left.group(0)}")
    return text


# For the VM only, added at the end of late.sh: the "Windows" the test disk pretends to have gets its firmware boot
# entry (kept out of the boot order), and the startup menu waits long enough for the test to press keys.
vm_only = r"""
in-target efibootmgr -C -L 'Windows Boot Manager' -d /dev/vda -p 1 -l '\EFI\Microsoft\Boot\bootmgfw.efi'
echo 'GRUB_TIMEOUT=40' >> $T/etc/default/grub
in-target update-grub
say "vm test: windows boot entry added"
"""
late = fill(template("TplLate"))
if "\nexit 0\n" not in late:
    sys.exit("late.sh no longer ends in 'exit 0': the VM additions have no place")
late = late.replace("\nexit 0\n", vm_only + "exit 0\n")

files = {
    "preseed.cfg": fill(template("TplPreseed")),
    "early.sh": fill(template("TplEarly")),
    "late.sh": late,
    "boot/grub/grub.cfg": fill(template("TplGrub")),
    "EFI/boot/grub.cfg": template("TplGrubStub"),
    "EFI/debian/grub.cfg": template("TplGrubStub"),
    "linstage.id": "linstage\n",
}
for name, text in files.items():
    path = out / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.encode("utf-8"))
print(f"rendered {len(files)} files into {out}")
