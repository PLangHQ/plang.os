#!/bin/bash
# setup.sh: a small test rig for the boot/encryption parts, with NO KVM and no root: QEMU and a software TPM from Ubuntu
# packages unpacked into $RIG, and a Debian 13 cloud image. Slow (software emulation) but private: it does not touch
# anyone's machine. Usage: test/rig/setup.sh   then   test/rig/fresh.sh   (a clean guest; root password "x")
set -euo pipefail
RIG=${RIG:-$HOME/vmrig}
mkdir -p "$RIG"/{lists/partial,cache/archives/partial,debs,root,tpm}
cd "$RIG"
O="-o Dir::State::Lists=$RIG/lists -o Dir::Cache=$RIG/cache -o Debug::NoLocking=1"
apt-get $O update -qq 2>&1 | tail -n 1 || true
P=$(apt-get $O -s install --no-install-recommends qemu-system-x86 swtpm swtpm-tools qemu-utils ipxe-qemu seabios 2>/dev/null | awk '/^Inst/{print $2}')
(cd debs && apt-get $O download $P qemu-system-common qemu-system-data ipxe-qemu seabios 2>&1 | tail -n 1)
for d in debs/*.deb; do dpkg-deb -x "$d" root; done
export LD_LIBRARY_PATH=$RIG/root/usr/lib/x86_64-linux-gnu:$RIG/root/lib/x86_64-linux-gnu
# shared libraries QEMU wants that the box lacks
for round in 1 2 3; do
    m=$(ldd root/usr/bin/qemu-system-x86_64 root/usr/bin/qemu-img | awk '/not found/{print $1}' | sort -u)
    [ -z "$m" ] && break
    for lib in $m; do
        p=$(echo "$lib" | sed -E 's/\.so\.([0-9]+).*/\1/; s/_/-/g' | tr A-Z a-z)
        (cd debs && apt-get $O download "$p" 2>/dev/null || apt-get $O download "${p%[0-9]}-${p##*[!0-9]}" 2>/dev/null || true)
    done
    for d in debs/*.deb; do dpkg-deb -x "$d" root; done
done
[ -s debian.qcow2 ] || curl -fsSL -o debian.qcow2 https://cloud.debian.org/images/cloud/trixie/latest/debian-13-nocloud-amd64.qcow2
root/usr/bin/qemu-img resize debian.qcow2 +4G
cp debian.qcow2 base.qcow2
root/usr/bin/qemu-system-x86_64 --version | head -n 1
