# test/rig: a private test machine for boot and disk encryption

No KVM, no root, nothing on anyone's computer: QEMU and a software TPM (swtpm) unpacked from Ubuntu packages, a Debian 13
cloud image, the serial console on a socket. Slow (a boot takes minutes) but free.

    test/rig/setup.sh                       # once: downloads ~700 MB into $RIG (default ~/vmrig)
    test/rig/fresh.sh &                     # a clean guest, root password "x"; `python3 -I test/rig/con.py 120 'login: *$'`
    # in the guest: resolvectl dns enp0s2 10.255.255.254 (the box's DNS), apt-get install dracut cryptsetup-bin
    #   systemd-cryptsetup tpm2-tools efibootmgr curl; then, with `python3 -I -m http.server 8765 --bind 127.0.0.1
    #   -d <a folder holding crypt/* and install-module.sh>` running here:  curl -fsS http://10.0.2.2:8765/install-module.sh | sh
    # poweroff, copy debian.qcow2 (and tpm/) as a snapshot, boot with test/rig/q.sh: the encryption starts at that boot.

NOTPM=1 boots without a security chip; CACHE=writeback and killing qemu is "pulling the plug".
Traps: `pkill -f` matches its own shell (use a bracket pattern); `unshare`-style timeouts ignore TERM; the box's DNS
server (10.0.2.3) loops inside the guest, use 10.255.255.254.
