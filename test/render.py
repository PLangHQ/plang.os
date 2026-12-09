#!/usr/bin/env python3
"""render.py <Stage-Debian.ps1> <payload> <outdir> <password-hash>

The files Stage-Debian.ps1 would put on LINSTAGE, from its own templates, with test values: fully unattended
partitioning, no WiFi. For the VM test only.
"""
import hashlib
import os
import pathlib
import re
import sys
import uuid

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
    # the staging partition's GPT id: Windows fills it in once it has made the partition; empty = early.sh does not check
    "STAGE_GUID": "",
    "ROTATE": "0",
    "KARGS": "",
    "WIFICOUNTRY": "IS",
    "EDITION": os.environ.get("EDITION", "kiosk"),
    # a machine installed with its admin (public values): VM_ADMIN_IDENTITY and VM_ADMIN_ADDRESS, or none
    "ADMIN_PRESET": ("cat > $T/var/lib/plangos/service/admin-preset.json <<'EOF'\n{\"identity\": \"%s\", \"address\": \"%s\"}\nEOF\nchmod 600 $T/var/lib/plangos/service/admin-preset.json"
                     % (os.environ["VM_ADMIN_IDENTITY"], os.environ["VM_ADMIN_ADDRESS"])) if os.environ.get("VM_ADMIN_IDENTITY") else "",
}


# WiFi as Stage-Debian.ps1 would write it for a WPA2 network: a made-up one that the VM itself provides
SSID, PASSPHRASE = "Heima", "prufa-lykill-123"
psk = hashlib.pbkdf2_hmac("sha1", PASSPHRASE.encode(), SSID.encode(), 4096, 32).hex()
wifi = template("TplWifi").rstrip("\n")
for key, value in {"UUID": str(uuid.uuid4()), "SSID_BYTES": "".join(f"{b};" for b in SSID.encode()),
                   "SEC": f"\n[wifi-security]\nkey-mgmt=wpa-psk\npsk={psk}\n"}.items():
    wifi = wifi.replace(f"@@{key}@@", value)
values["WIFI"] = wifi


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
mount -t efivarfs efivarfs $T/sys/firmware/efi/efivars   # in-target does not carry it over from the installer
in-target efibootmgr -q -c -L 'Windows Boot Manager' -d /dev/vda -p 1 -l '\EFI\Microsoft\Boot\bootmgfw.efi'
# in the boot order, after debian, as a real Windows entry is: an entry outside the order did not survive a boot here
cat > $T/var/tmp/vm-order.sh <<'EOF'
list=$(efibootmgr)
pick() { echo "$list" | while read -r e n; do case "$n" in "$1"*) e=${e#Boot}; echo "${e%\*}"; break ;; esac; done; }
efibootmgr -q -o "$(pick debian),$(pick 'Windows Boot Manager')"
efibootmgr
EOF
in-target sh /var/tmp/vm-order.sh
if in-target sh -c 'efibootmgr | grep -q "Windows Boot Manager"'; then say 'vm test: firmware lists Windows Boot Manager'
else say 'vm test: NO Windows Boot Manager entry was made'; fi
umount $T/sys/firmware/efi/efivars
echo 'GRUB_TIMEOUT=40' >> $T/etc/default/grub
# the test installs with console=ttyS0, so GRUB was set up for the serial line only: the screen and keyboard too
echo 'GRUB_TERMINAL="console serial"' >> $T/etc/default/grub
# the kernel line: the console on the serial line too (late.sh sets GRUB_CMDLINE_LINUX, which replaced the installer's)
sed -i 's/^GRUB_CMDLINE_LINUX="/GRUB_CMDLINE_LINUX="console=ttyS0 /' $T/etc/default/grub
# the signed boot image carries its own command line (made earlier in late.sh, before the line above): make it again
in-target /usr/local/sbin/plangos-uki || say "vm test: plangos-uki failed the second time"
in-target update-grub
# the first boot takes the menu's Windows entry by itself, once; the next boot is the default again
in-target grub-reboot Windows
say "vm test: windows boot entry added"

# two pretend radios: wlan0 is the access point (not NetworkManager's), wlan1 is the machine's own WiFi
mkdir -p $T/var/local-repo
cp -a /hd-media/repo/. $T/var/local-repo/
echo 'deb [trusted=yes] file:/var/local-repo ./' > $T/etc/apt/linstage.list
in-target apt-get $APT update
in-target env DEBIAN_FRONTEND=noninteractive apt-get $APT install -y --no-install-recommends hostapd dnsmasq-base
rm -rf $T/var/local-repo $T/etc/apt/linstage.list
echo mac80211_hwsim > $T/etc/modules-load.d/vm-wifi.conf
printf '[keyfile]\nunmanaged-devices=interface-name:wlan0\n' > $T/etc/NetworkManager/conf.d/vm-ap.conf
cat > $T/etc/vm-ap.conf <<'EOF'
interface=wlan0
driver=nl80211
ssid=Heima
hw_mode=g
channel=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=prufa-lykill-123
EOF
cat > $T/usr/local/sbin/vm-wifi <<'EOF'
#!/bin/sh
modprobe mac80211_hwsim radios=2
sleep 5
/usr/sbin/hostapd -B /etc/vm-ap.conf
ip addr add 10.9.9.1/24 dev wlan0
/usr/sbin/dnsmasq --interface=wlan0 --bind-interfaces --port=0 --dhcp-range=10.9.9.10,10.9.9.50
for i in $(seq 1 30); do
    sleep 4
    state=$(nmcli -g GENERAL.STATE device show wlan1 2>/dev/null)
    case $state in 100*) break ;; esac
done
{
    echo "VMWIFI state=${state%% *}"
    iw dev wlan1 link | while read -r line; do echo "VMWIFI $line"; done
    nmcli -t device status | while read -r line; do echo "VMWIFI $line"; done
} > /dev/ttyS0
diag() { echo "VMDIAG == $1"; shift; "$@" 2>&1 | tail -n 30 | while read -r line; do echo "VMDIAG $line"; done; }
{
    # the browser comes up after the network: wait for it, and count what was looked at (0 of 0 proves nothing)
    for i in $(seq 1 30); do ps -C chromium >/dev/null && break; sleep 4; done
    sleep 15
    diag 'sandbox: --no-sandbox should be in 0 of more than 0' sh -c 'all=$(ps -ww -o args= -C chromium); echo "chromium processes: $(echo "$all" | grep -c .), with --no-sandbox: $(echo "$all" | grep -c -- --no-sandbox)"'
    diag 'how chromium was started' sh -c "ps -ww -o args= -C chromium | head -n 1 | tr ' ' '\n'"
    diag 'file systems' lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
    diag 'disk use: what the installed system takes' sh -c "df -h / /boot /boot/efi; du -xsh /usr /var /opt /boot /boot/efi /lib/firmware 2>/dev/null"
    diag 'firmware boot entries' efibootmgr
    diag 'links' ip -br link
    diag 'the pretend access point' ls -l /usr/sbin/hostapd /usr/sbin/dnsmasq /etc/vm-ap.conf
    diag 'connection file' ls -l /etc/NetworkManager/system-connections
    diag 'install log, end' tail -n 25 /var/log/linstage.log
    diag 'NetworkManager' journalctl -b -u NetworkManager --no-pager
    diag 'kernel warning, start' sh -c "dmesg | grep -a -m1 -A8 'cut here'"
    diag 'desktop files' ls -l /usr/local/share/plangos
    diag 'kernel line' cat /proc/cmdline
    diag 'GRUB settings' grep -E '^GRUB_' /etc/default/grub
    diag 'menu kernel lines' sh -c "grep -m4 'vmlinuz' /boot/grub/grub.cfg"
    diag 'initramfs: what of plangos is in it' sh -c "lsinitrd /boot/initrd.img-\$(uname -r) | grep -E 'plangos|systemd-cryptsetup|tpm' | head -n 12"
    diag 'which initramfs generator' sh -c "ls -l /boot/initrd.img-*; dpkg -l dracut initramfs-tools 2>&1 | grep -E '^(ii|rc|un)|no packages'"
    diag 'plangos-boot (the module, in the initramfs)' journalctl -b -u plangos-boot --no-pager
    diag 'processes' ps -eo pid,ppid,user,rss,pcpu,comm
    diag 'plang, cage and chromium said' journalctl -b -u plangos --no-pager
    diag 'no shell: the account, the consoles, the menu' sh -c "getent passwd test; systemctl is-enabled getty@tty1.service serial-getty@ttyS0.service; grep -c -- --unrestricted /boot/grub/grub.cfg; grep -c password_pbkdf2 /boot/grub/grub.cfg; ls -ld /var/lib/plangos; id test; cat /etc/apt/apt.conf.d/20auto-upgrades; systemctl is-enabled apt-daily-upgrade.timer"
    diag 'kernel and services' journalctl -b -p warning --no-pager
} > /dev/ttyS0
EOF
chmod 755 $T/usr/local/sbin/vm-wifi
cat > $T/etc/systemd/system/vm-wifi.service <<'EOF'
[Unit]
Description=VM test: a pretend access point, and what NetworkManager made of it
After=NetworkManager.service systemd-modules-load.service

[Service]
Type=simple
ExecStart=/usr/local/sbin/vm-wifi
RemainAfterExit=yes
KillMode=none

[Install]
WantedBy=multi-user.target
EOF
in-target systemctl enable vm-wifi.service
say "vm test: pretend wifi added"
"""
if os.environ.get("SKIP_WINDOWS"):
    # no boot 1: nothing takes the Windows entry for one boot, and the menu need not wait for the test's keys
    vm_only = vm_only.replace("in-target grub-reboot Windows\n", "").replace("GRUB_TIMEOUT=40", "GRUB_TIMEOUT=3")
if os.environ.get("EDITION") == "terminal":
    # no browser to wait for (up to 135 s: a QUICK run stops the boot before the diagnostics would print)
    vm_only = vm_only.replace("    for i in $(seq 1 30); do ps -C chromium >/dev/null && break; sleep 4; done\n    sleep 15\n", "")
late = fill(template("TplLate"))
if "\nexit 0\n" not in late:
    sys.exit("late.sh no longer ends in 'exit 0': the VM additions have no place")
# only before the script's own last "exit 0": the same line also ends a script that late.sh writes (a heredoc)
head, _, tail = late.rpartition("\nexit 0\n")
if tail.strip() or head.count(vm_only.strip()):
    sys.exit("late.sh does not end in 'exit 0': the VM additions have no place")
late = head + "\n" + vm_only + "exit 0\n"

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
