#!/bin/bash
# fresh.sh: boot a clean copy of the cloud image with a throwaway root password ("x") on the serial console
RIG=${RIG:-$HOME/vmrig}
cp "$RIG/base.qcow2" "$RIG/debian.qcow2"
c() { printf 'type=11,value=io.systemd.credential:%s' "$1"; }
exec "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/q.sh" "$RIG/debian.qcow2" -smbios "$(c passwd.plaintext-password.root=x)" \
  -smbios "$(c firstboot.timezone=UTC)" -smbios "$(c firstboot.locale=C.UTF-8)" -smbios "$(c firstboot.keymap=us)"
