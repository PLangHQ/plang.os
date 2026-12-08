#!/bin/sh
# install.sh [logo.png]: put the plangOS splash on this system and make it Plymouth's theme. Run as root with the
# packages plymouth and plymouth-label installed. Afterwards the initramfs must be rebuilt (dracut with the plymouth
# module) and the kernel command line needs "splash".
set -eu
here=$(dirname "$(realpath "$0")")
logo=${1:-$here/../desktop/plang.png}
dir=/usr/share/plymouth/themes/plangos
mkdir -p $dir /etc/plymouth
install -m 644 "$here/plangos/plangos.plymouth" "$here/plangos/plangos.script" $dir/
install -m 644 "$logo" $dir/logo.png
printf '[Daemon]\nTheme=plangos\nShowDelay=0\n' > /etc/plymouth/plymouthd.conf
