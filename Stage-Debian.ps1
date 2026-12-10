<#
.SYNOPSIS
  Stage an unattended, offline Debian install (Chromium-only GUI) on this machine's internal disk. No USB.
  UNTESTED - run with -DryRun first, then on a machine you can afford to break.

.DESCRIPTION
  Needs the payload folder from build-payload.sh (run that in WSL/Debian first).

  1. Asks: GB for Linux and a password. Locale, keyboard, timezone, hostname, user and WiFi come from Windows
     (asked only where Windows has no answer).
  2. Shrinks C:, creates a small FAT32 partition LINSTAGE (installer + offline repo + generated config).
  3. Adds a ONE-TIME firmware boot entry (Windows stays default if anything goes wrong).
  4. Debian's installer (hd-media + preseed) installs into the unallocated space only, reusing the existing ESP,
     then GRUB lists Debian first and Windows second.
  5. Back in Windows:  .\Stage-Debian.ps1 -Cleanup   (removes LINSTAGE, boot entry, gives the space back to C:)

  By default the installer PAUSES at the partitioning summary ("write changes to disk?") so you can read it.
  Add -NoConfirm once you trust it.

.EXAMPLE
  .\Stage-Debian.ps1 -Payload D:\payload -DryRun       # prompts + writes generated files to .\dryrun-out, touches nothing
  .\Stage-Debian.ps1 -Payload D:\payload -Reboot
#>
[CmdletBinding()]
param(
    [string]$Payload = '',            # default: the payload folder beside this script
    [string]$SourceDrive = 'C',
    [int]$KeepFreeGB = 15,          # always leave this much free inside Windows
    [switch]$DryRun,
    [switch]$HardwareReport,        # print what this machine is (disks, controllers, BIOS) as JSON and stop; no admin needed
    [switch]$AnswersOnly,           # ask the questions, write the files to .\answers-out; no admin, no disk, no payload needed
    [switch]$NoConfirm,            # fully unattended partitioning (no "write changes?" pause)
    [ValidateSet('kiosk', 'terminal')]
    [string]$Edition = 'kiosk',     # what the screen is: kiosk (one app, full screen) or terminal (text on the console)
    [ValidateSet(-1, 0, 90, 180, 270)]
    [int]$Rotate = -1,              # how Windows would say the screen is turned (0/90/180/270); -1 = as Windows has it now
    [int]$LinuxGB = 0,              # GB of disk space for Linux: no question about it (for a remote run without a keyboard)
    [string]$PasswordFile = '',     # the Linux user's password, first line of this file; the file is deleted after it is read
    [string]$WifiPassphraseFile = '', # the WiFi passphrase when Windows does not give it; deleted after it is read
    [switch]$NoWifi,                # no WiFi, and no question about it
    [string]$AdminIdentity = '',    # for a machine nobody sits at (a server, a Pi): its admin's identity ...
    [string]$AdminAddress = '',     # ... and iroh address (64 hex). The machine calls the admin and is admitted with no question
    [switch]$Yes,                   # no "Type YES" question: the disk is changed at once (run -DryRun first)
    [switch]$SuspendBitLocker,      # suspend BitLocker on the source drive for 3 Windows boots
    [switch]$Reboot,
    [switch]$Cleanup
)
$ErrorActionPreference = 'Stop'
# PowerShell variables are case-insensitive: the later "$linuxGB = 0" would overwrite the parameter -LinuxGB
$requestedLinuxGB = $LinuxGB
# not in the param block: Windows PowerShell 5.1 has no $PSScriptRoot there when run with -File
if (-not $Payload) { $Payload = Join-Path $PSScriptRoot 'payload' }
$SourceDrive = $SourceDrive.TrimEnd(':')
$Label = 'LINSTAGE'
$StateFile = Join-Path $env:ProgramData 'linstage.txt'

# ---------------------------------------------------------------- crypto (C# 5 compatible)
if (-not ('LinStage.Crypto' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Security.Cryptography;

namespace LinStage {
    public static class Crypto {
        const string Itoa64 = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
        static readonly int[] Order = {
            0,21,42, 22,43,1, 44,2,23, 3,24,45, 25,46,4, 47,5,26, 6,27,48, 28,49,7, 50,8,29, 9,30,51,
            31,52,10, 53,11,32, 12,33,54, 34,55,13, 56,14,35, 15,36,57, 37,58,16, 59,17,38, 18,39,60,
            40,61,19, 62,20,41 };

        static byte[] Repeat(byte[] src, int len) {
            byte[] r = new byte[len];
            for (int i = 0; i < len; i++) r[i] = src[i % src.Length];
            return r;
        }
        static void B64(StringBuilder sb, int b2, int b1, int b0, int n) {
            int w = (b2 << 16) | (b1 << 8) | b0;
            for (int i = 0; i < n; i++) { sb.Append(Itoa64[w & 0x3f]); w >>= 6; }
        }
        static void W(MemoryStream ms, byte[] b) { ms.Write(b, 0, b.Length); }

        // glibc/Drepper SHA-512 crypt, 5000 rounds ("$6$salt$hash"), as used by /etc/shadow
        public static string Sha512Crypt(string password, string salt) {
            byte[] pw = Encoding.UTF8.GetBytes(password);
            if (salt.Length > 16) salt = salt.Substring(0, 16);
            byte[] sl = Encoding.ASCII.GetBytes(salt);
            using (SHA512 sha = SHA512.Create()) {
                MemoryStream m = new MemoryStream();
                W(m, pw); W(m, sl); W(m, pw);
                byte[] B = sha.ComputeHash(m.ToArray());

                MemoryStream a = new MemoryStream();
                W(a, pw); W(a, sl);
                int cnt = pw.Length;
                for (; cnt > 64; cnt -= 64) a.Write(B, 0, 64);
                a.Write(B, 0, cnt);
                for (int n = pw.Length; n > 0; n >>= 1) {
                    if ((n & 1) != 0) a.Write(B, 0, 64); else W(a, pw);
                }
                byte[] A = sha.ComputeHash(a.ToArray());

                MemoryStream dp = new MemoryStream();
                for (int i = 0; i < pw.Length; i++) W(dp, pw);
                byte[] P = Repeat(sha.ComputeHash(dp.ToArray()), pw.Length);

                MemoryStream ds = new MemoryStream();
                for (int i = 0; i < 16 + A[0]; i++) W(ds, sl);
                byte[] S = Repeat(sha.ComputeHash(ds.ToArray()), sl.Length);

                byte[] C = A;
                for (int i = 0; i < 5000; i++) {
                    MemoryStream c = new MemoryStream();
                    if ((i & 1) != 0) W(c, P); else W(c, C);
                    if (i % 3 != 0) W(c, S);
                    if (i % 7 != 0) W(c, P);
                    if ((i & 1) != 0) W(c, C); else W(c, P);
                    C = sha.ComputeHash(c.ToArray());
                }
                StringBuilder sb = new StringBuilder("$6$" + salt + "$");
                for (int k = 0; k < Order.Length; k += 3)
                    B64(sb, C[Order[k]], C[Order[k + 1]], C[Order[k + 2]], 4);
                B64(sb, 0, 0, C[63], 2);
                return sb.ToString();
            }
        }

        public static string RandomSalt(int n) {
            byte[] r = new byte[n];
            using (RandomNumberGenerator g = RandomNumberGenerator.Create()) { g.GetBytes(r); }
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < n; i++) sb.Append(Itoa64[r[i] & 0x3f]);
            return sb.ToString();
        }
    }
}
'@
}

# ---------------------------------------------------------------- helpers
function Ask([string]$q, [string]$def) {
    $r = Read-Host ("{0} [{1}]" -f $q, $def)
    if ([string]::IsNullOrWhiteSpace($r)) { return $def }
    return $r.Trim()
}
function Read-Secret([string]$q) {
    $s = Read-Host $q -AsSecureString
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}
function Write-Lf([string]$path, [string]$text) {
    $dir = Split-Path $path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($path, ($text -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
}
function Fill([string]$tpl, [hashtable]$vars) {
    foreach ($k in $vars.Keys) { $tpl = $tpl.Replace("@@$k@@", [string]$vars[$k]) }
    if ($tpl -match '@@[A-Z0-9_]+@@') { throw "Unfilled placeholder in template: $($Matches[0])" }
    return $tpl
}
function Run-Bcd([string[]]$a) {
    $o = (& bcdedit @a 2>&1) | Out-String
    if ($LASTEXITCODE -ne 0) { throw "bcdedit $($a -join ' ') failed: $o" }
    return $o
}

# ---------------------------------------------------------------- Windows -> Linux mappings
function Get-IanaTimeZone {
    $win = [TimeZoneInfo]::Local.Id
    $region = 'US'
    try { $region = [Globalization.RegionInfo]::CurrentRegion.TwoLetterISORegionName } catch {}
    try {   # PowerShell 7 / .NET 6+ with ICU
        $r = $null
        if ([TimeZoneInfo]::TryConvertWindowsIdToIanaId($win, $region, [ref]$r)) { return $r }
    } catch {}
    try {   # Windows PowerShell 5.1: use the Unicode CLDR table
        $raw = (Invoke-WebRequest -UseBasicParsing -TimeoutSec 20 'https://raw.githubusercontent.com/unicode-org/cldr/main/common/supplemental/windowsZones.xml').Content
        [xml]$x = $raw
        $z = @($x.supplementalData.windowsZones.mapTimezones.mapZone | Where-Object { $_.other -eq $win })
        $hit = $z | Where-Object { $_.territory -eq $region } | Select-Object -First 1
        if (-not $hit) { $hit = $z | Where-Object { $_.territory -eq '001' } | Select-Object -First 1 }
        if ($hit) { return (($hit.type -split ' ')[0]) }
    } catch {}
    return ''   # unknown: asked
}

function Get-XkbLayout {   # returns @(layout, variant)
    # the keyboard in use: the default the person set; else the one of the Windows culture's language (the
    # language list's first entry may be English with a keyboard they never type on); else the first
    $klid = ''; $tip = ''
    try { $tip = [string](Get-WinDefaultInputMethodOverride).InputMethodTip } catch {}
    try {
        if (-not $tip) {
            $all = @(Get-WinUserLanguageList)
            $mine = (Get-Culture).TwoLetterISOLanguageName
            $match = @($all | Where-Object { ($_.LanguageTag -split '-')[0] -eq $mine })
            if ($match.Count -eq 0) { $match = $all }
            $tip = $match[0].InputMethodTips | Select-Object -First 1
        }
        if ($tip -match '^[0-9A-Fa-f]{4}:([0-9A-Fa-f]{8})$') { $klid = $Matches[1].ToUpper() }
    } catch {}
    $full = @{ '00020409' = @('us', 'intl'); '0000100C' = @('ch', 'fr'); '0000080C' = @('be', '') }
    $low = @{
        '0409'='us'; '0809'='gb'; '1809'='ie'; '040F'='is'; '0407'='de'; '0C07'='at'; '0807'='ch'; '040C'='fr'
        '080C'='be'; '0C0C'='ca'; '0410'='it'; '040A'='es'; '0C0A'='es'; '0816'='pt'; '0416'='br'; '0413'='nl'
        '0813'='be'; '0414'='no'; '0814'='no'; '041D'='se'; '040B'='fi'; '0406'='dk'; '0415'='pl'; '0405'='cz'
        '041B'='sk'; '040E'='hu'; '0418'='ro'; '0419'='ru'; '0422'='ua'; '041F'='tr'; '0408'='gr'; '0424'='si'
        '041A'='hr'; '0402'='bg'; '0425'='ee'; '0426'='lv'; '0427'='lt'
    }
    if ($full.ContainsKey($klid)) { return $full[$klid] }
    if ($klid.Length -eq 8) {
        $k = $klid.Substring(4)
        if ($low.ContainsKey($k)) { return @($low[$k], '') }
    }
    return @('', '')   # unknown: asked
}

function Get-WindowsWifi {   # @{Ssid; Key}: Key '' = open network, $null = Windows would not give it
    $r = @{ Ssid = ''; Key = $null }
    try { $m = (netsh wlan show interfaces) | Select-String '^\s*SSID\s*:\s*(.+)$' } catch { return $r }
    if (-not $m) { return $r }
    $r.Ssid = $m.Matches[0].Groups[1].Value.Trim()
    # the profile as XML: its element names are the same in every Windows language
    $dir = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        & netsh wlan export profile "name=$($r.Ssid)" key=clear "folder=$dir" | Out-Null
        $f = Get-ChildItem $dir -Filter *.xml | Select-Object -First 1
        if ($f) {
            [xml]$x = Get-Content $f.FullName -Raw
            $s = $x.WLANProfile.MSM.security
            if ($s.authEncryption.authentication -eq 'open') { $r.Key = '' }
            elseif ($s.sharedKey -and $s.sharedKey.protected -eq 'false') { $r.Key = [string]$s.sharedKey.keyMaterial }
        }
    } catch {} finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }   # it holds the key in clear
    return $r
}

function Test-Admin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---------------------------------------------------------------- templates (LF-normalised on write)
$TplPreseed = @'
# generated by Stage-Debian.ps1
# the installer itself speaks English (early on it has nothing else); late.sh gives the system Windows' locale
d-i debian-installer/locale string en_US.UTF-8
d-i keyboard-configuration/xkb-keymap select @@XKB@@
d-i keyboard-configuration/layoutcode string @@XKB@@
d-i keyboard-configuration/variantcode string @@VARIANT@@
d-i keyboard-configuration/modelcode string pc105
d-i console-setup/ask_detect boolean false

# said on the console (and so in the installer's log) as soon as this file is read
d-i preseed/early_command string echo 'LINSTAGE: preseed.cfg read' >/dev/console

# no network during install: everything comes from the ISO + the offline repo; a machine where the installer
# finds no network card (or only one it has no driver for) goes on without asking for a driver
d-i ethdetect/module_select select no ethernet card
d-i netcfg/enable boolean false
d-i netcfg/get_hostname string @@HOST@@
d-i netcfg/get_domain string
d-i hw-detect/load_firmware boolean false
d-i apt-setup/use_mirror boolean false
d-i apt-setup/cdrom/set-first boolean false
d-i apt-setup/cdrom/set-next boolean false
d-i apt-setup/cdrom/set-failed boolean false
d-i apt-setup/disable-cdrom-entries boolean true

# local RTC so Windows and Linux agree on the time
d-i clock-setup/utc boolean false
d-i time/zone string @@TZ@@
d-i clock-setup/ntp boolean false

d-i passwd/root-login boolean false
d-i passwd/make-user boolean true
d-i passwd/user-fullname string @@USER@@
d-i passwd/username string @@USER@@
d-i passwd/user-password-crypted password @@HASH@@
d-i user-setup/allow-password-weak boolean true
d-i user-setup/encrypt-home boolean false

# partitioning: ONLY the largest free region of the Windows disk; existing ESP is reused
d-i partman/early_command string sh /hd-media/early.sh
# NEVER preseed partman-auto/method or partman-auto/disk: with a method set and one disk (or a disk named) the
# installer writes a NEW partition table over the WHOLE disk, Windows and all. With neither, it asks how to
# partition, and that answer (biggest_free) keeps every existing partition.
# no swap, on purpose: "do you want to go back and add one?" no
d-i partman-basicfilesystems/no_swap boolean false
d-i partman-auto/init_automatically_partition select biggest_free
d-i partman-auto/expert_recipe string \
      linstage :: \
              538 538 1075 free \
                      $iflabel{ gpt } \
                      $reusemethod{ } \
                      method{ efi } \
                      format{ } \
              . \
              1024 1100 1024 ext4 \
                      $primary{ } \
                      method{ format } format{ } \
                      use_filesystem{ } filesystem{ ext4 } \
                      mountpoint{ /boot } \
              . \
              500 10000 1000000000 ext4 \
                      $primary{ } \
                      method{ format } format{ } \
                      use_filesystem{ } filesystem{ ext4 } \
                      mountpoint{ / } \
              .
@@PARTMAN_CONFIRM@@

d-i base-installer/install-recommends boolean false
tasksel tasksel/first multiselect
d-i pkgsel/run_tasksel boolean false
d-i pkgsel/upgrade select none
popularity-contest popularity-contest/participate boolean false
d-i grub-installer/with_other_os boolean true
d-i grub-installer/only_debian boolean false
d-i finish-install/reboot_in_progress note
d-i preseed/late_command string sh /hd-media/late.sh
'@

$TplEarly = @'
#!/bin/sh
# Runs in the installer (busybox) before partitioning. Finds the Windows disk and refuses to continue
# unless the free region is big enough. Aborting = reboot, nothing written.
NEED_MIB=@@NEED_MIB@@
# a trace on the staging partition (readable from Windows as D:\early.log when the screen is not): every line, and on a
# bail the installer's own log. /hd-media is mounted read-only by the installer: asked to be writable, if it will.
TRACE=/hd-media/early.log
mount -o remount,rw /hd-media 2>/dev/null
say() { echo "LINSTAGE: $*" >/dev/console 2>&1; logger -t linstage "$*" 2>/dev/null; echo "$(date +%T) $*" >>$TRACE 2>/dev/null; }
bail() {
    say "$*"; say "Aborting before any disk change; rebooting in 30s."
    { echo "--- /proc/partitions"; cat /proc/partitions; echo "--- /sys/block"; ls /sys/block; echo "--- /proc/mounts"; cat /proc/mounts
      echo "--- syslog"; tail -n 80 /var/log/syslog; } >>$TRACE 2>&1
    # one picture of the screen (raw frame buffer: width x height, bits per pixel and bytes per line are in the next line)
    if [ -c /dev/fb0 ] && mkdir -p /hd-media/fb 2>/dev/null; then
        echo "frame buffer: $(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null) $(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null) bpp, stride $(cat /sys/class/graphics/fb0/stride 2>/dev/null)" >>$TRACE
        cat /dev/fb0 >/hd-media/fb/last.raw 2>/dev/null
    fi
    sync; sleep 30; reboot -f; exit 1
}
say "early.sh starts: $(grep -c . /proc/partitions) lines in /proc/partitions, blocks: $(ls /sys/block | tr '\n' ' ')"

# a file system on a flash chip: no discard of the whole partition first and no zeroing of the inode tables and the journal
# (mke2fs.conf of the installer; its own default is to discard and, on this kernel, to write them all). The first test machine
# (eMMC) failed to make a 41 GB ext4 ("Failed to create a file system", partition #8). Fewer writes are what is tried.
if [ -f /etc/mke2fs.conf ] && ! grep -q 'discard' /etc/mke2fs.conf; then
    sed -i 's/^\[defaults\]/[defaults]\n\tdiscard = false\n\tlazy_itable_init = true\n\tlazy_journal_init = true/' /etc/mke2fs.conf
    say "mke2fs.conf: $(grep -c -E 'discard|lazy_' /etc/mke2fs.conf) lines for discard/lazy init"
fi

# NO writes to the eMMC here beyond a few trace lines: the first run on the test machine (Debian 6.12 installer kernel, a
# controller with the command queue engine) logged "mmc0: running CQE recovery" and write errors in the staging partition
# while this script wrote 4 MB frame buffer pictures and a copy of the log in the background (Windows wrote 3 GB there
# without trouble). The picture and the log are written once, when the script stops (see bail), not on a timer.
# a sign of life while the installer scans the disks and partitions (its bar can stand at 0% for minutes on a slow flash chip):
# a line on the console every 15 s until the new system is mounted, at most half an hour
# THE LOOP MUST LET GO OF THE PIPE: the installer runs this script through log-output, which waits until every process
# that inherited its stdout/stderr has closed them, and the partitioner does not start before that (on the test machine
# the bar stood at 0% for 15 minutes for exactly this reason). So: stdin, stdout and stderr of the loop are all redirected,
# and it writes to the console itself.
( n=0; while ! grep -q ' /target ' /proc/mounts && [ $n -lt 120 ]; do n=$((n + 1)); sleep 15
  echo "LINSTAGE: working ($((n * 15)) s). The disk scan can take 15 minutes; do not switch off." >/dev/console 2>&1; done ) </dev/null >/dev/null 2>&1 &

DEV=$(grep ' /hd-media ' /proc/mounts | head -n 1 | cut -d' ' -f1)
[ -n "$DEV" ] || bail "staging partition not mounted at /hd-media"
# Windows made this staging partition and knows its id (the GPT partition GUID): the disk is the one that holds exactly it
WANT_GUID=@@STAGE_GUID@@
if [ -n "$WANT_GUID" ]; then
    GOT_GUID=$(blkid -s PARTUUID -o value "$DEV" 2>/dev/null | tr 'A-F' 'a-f')
    say "staging partition $DEV: id '$GOT_GUID', expected '$WANT_GUID'"
    # an id that cannot be read here proves nothing either way: go on; an id that differs is a different partition: stop
    [ -z "$GOT_GUID" ] || [ "$GOT_GUID" = "$WANT_GUID" ] || bail "the staging partition is not the one Windows made (id '$GOT_GUID' instead of '$WANT_GUID')"
fi
BASE=${DEV##*/}
DISK=/dev/$(echo "$BASE" | sed 's/p\{0,1\}[0-9]\{1,\}$//')
[ -b "$DISK" ] || bail "disk $DISK not found (derived from $DEV)"

D=${DISK##*/}

# WRITE TEST BEFORE ANYTHING IS CHANGED: some flash controllers fail under a long run of writes with the installer's kernel
# (the first test machine: "running CQE recovery" + I/O errors during mkfs, after the partition table was already changed).
# 256 MB are written to our own staging partition with a flush, and the kernel log is read for new errors. A machine that
# fails here is stopped with a message while Windows is still untouched.
FREE_KB=$(df -k /hd-media 2>/dev/null | awk 'NR>1 {print $4}' | tail -n 1)
if [ "${FREE_KB:-0}" -gt 400000 ]; then
    BADRE='CQE recovery|I/O error|cqhci: timeout|mmc[0-9]+: .*(error|timeout)|Buffer I/O'
    BEFORE=$(dmesg | grep -c -E "$BADRE")
    say "write test: 256 MB to the staging partition"
    dd if=/dev/zero of=/hd-media/writetest.bin bs=1M count=256 conv=fsync 2>>$TRACE; DDRC=$?
    sync; rm -f /hd-media/writetest.bin; sync
    AFTER=$(dmesg | grep -c -E "$BADRE")
    if [ "$DDRC" -ne 0 ] || [ "$AFTER" -gt "$BEFORE" ]; then
        { echo "--- kernel log of the write test"; dmesg | grep -E "$BADRE" | tail -n 30; } >>$TRACE 2>&1
        bail "The disk failed a write test ($((AFTER - BEFORE)) new errors; dd exit $DDRC). Nothing was changed; Windows is as it was. If this is an eMMC: look in the BIOS for the eMMC speed mode (HS400) and turn it off."
    fi
    say "write test passed"
else
    say "write test skipped: only ${FREE_KB:-?} KB free in the staging partition"
fi

# the installer takes the biggest free region of ANY disk: with a second disk it might not be ours
for other in /sys/block/*; do
    # an eMMC chip shows up as mmcblk0 plus mmcblk0boot0, mmcblk0boot1 and mmcblk0rpmb: its own parts, not other disks
    case ${other##*/} in "$D"|"$D"boot[0-9]*|"$D"rpmb|loop*|ram*|sr*|fd*|zram*) continue ;; esac
    [ "$(cat "$other/removable" 2>/dev/null)" = 1 ] && continue
    bail "more than one disk (${other##*/} besides $D): not supported yet"
done

# the largest gap between partitions, from the kernel's own table (the installer has no parted command);
# anything unreadable stops here
TOTAL=$(cat "/sys/block/$D/size") || bail "cannot read the size of $D"
end=2048 max=0 count=0
for p in $(for d in /sys/block/"$D"/"$D"*; do [ -f "$d/start" ] && [ -f "$d/size" ] || continue; echo "$(cat "$d/start"):$(cat "$d/size")"; done | sort -n); do
    s=${p%:*} n=${p#*:}
    [ -n "$s" ] && [ -n "$n" ] || bail "cannot read a partition of $D"
    [ $((s - end)) -gt $max ] && max=$((s - end))
    end=$((s + n)) count=$((count + 1))
done
[ $count -ge 2 ] || bail "found $count partitions on $D: not a Windows disk"
[ $((TOTAL - 34 - end)) -gt $max ] && max=$((TOTAL - 34 - end))
MAX_MIB=$((max / 2048))
say "disk $DISK: $count partitions, largest free region $MAX_MIB MiB, need >= $NEED_MIB MiB"
[ "$MAX_MIB" -ge "$NEED_MIB" ] || bail "not enough free space on $DISK"
exit 0
'@

$TplLate = @'
#!/bin/sh
# Runs in the installer after the base system is installed, before reboot.
T=/target
LOG=$T/var/log/linstage.log
say() { echo "LINSTAGE: $*" >/dev/console 2>&1; echo "LINSTAGE: $*"; }
exec >>"$LOG" 2>&1
set -x
# the log also goes to the staging partition (readable from Windows) when this script ends, however it ends
trap 'cp "$LOG" /hd-media/late.log 2>/dev/null; sync' EXIT

say "installing Chromium + cage from the offline repo"
mkdir -p $T/var/local-repo
cp -a /hd-media/repo/. $T/var/local-repo/
echo 'deb [trusted=yes] file:/var/local-repo ./' > $T/etc/apt/linstage.list
APT="-o Dir::Etc::sourcelist=/etc/apt/linstage.list -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0"
in-target apt-get $APT update
# the list is the payload's own file, read here (not written into this script by Windows, which once left a placeholder)
PKGS=$(tr -s ' \r\n\t' ' ' </hd-media/packages.txt)
in-target env DEBIAN_FRONTEND=noninteractive apt-get $APT install -y --no-install-recommends $PKGS || say "WARNING: installing the packages failed"
rm -rf $T/var/local-repo $T/etc/apt/linstage.list
in-target apt-get clean
rm -rf $T/var/lib/apt/lists/*
if [ ! -x $T/usr/bin/cage ] || [ ! -x $T/usr/bin/chromium ]; then
    say "WARNING: cage/chromium missing, see /var/log/linstage.log on the new system"; sleep 20
fi

# normal apt sources for later updates
cat > $T/etc/apt/sources.list.d/debian.sources <<'EOF'
Types: deb
URIs: http://deb.debian.org/debian
Suites: @@SUITE@@ @@SUITE@@-updates
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: @@SUITE@@-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF

# the system speaks what Windows did (the installer spoke English)
l='@@LOCALE@@'   # Windows has pairs Linux lacks (English in Iceland): those become en_US
[ -f "$T/usr/share/i18n/locales/${l%.UTF-8}" ] || { say "no Linux locale $l: using en_US.UTF-8"; l=en_US.UTF-8; }
echo "$l UTF-8" >> $T/etc/locale.gen
in-target locale-gen
echo "LANG=$l" > $T/etc/default/locale

echo '@@HOST@@' > $T/etc/hostname
cat > $T/etc/hosts <<'EOF'
127.0.0.1	localhost
127.0.1.1	@@HOST@@
::1	localhost ip6-localhost ip6-loopback
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
EOF

echo 'options cfg80211 ieee80211_regdom=@@WIFICOUNTRY@@' > $T/etc/modprobe.d/linstage-regdom.conf
@@WIFI@@

# PlangOS desktop: one local page; Chromium may open nothing else
# Never set DeveloperToolsAvailability to 2: plang drives the browser through the developer-tools protocol, and with
# it Chromium starts and then nothing happens (a white screen, no error). Developer tools are blocked by address.
mkdir -p $T/usr/local/share/plangos $T/etc/chromium/policies/managed
cp /hd-media/desktop/desktop.html /hd-media/desktop/plang.png $T/usr/local/share/plangos/
# for every Chromium on the machine (an installed app's too): no pinch zoom, and a sideways swipe is not back/forward
mkdir -p $T/etc/chromium.d
echo 'export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --disable-pinch --overscroll-history-navigation=0"' > $T/etc/chromium.d/plangos-kiosk
cat > $T/etc/chromium/policies/managed/plangos.json <<'EOF'
{
  "URLBlocklist": ["*", "devtools://*", "chrome://*"],
  "URLAllowlist": ["file:///usr/local/share/plangos"],
  "PrintingEnabled": false,
  "AllowFileSelectionDialogs": false,
  "DownloadRestrictions": 3,
  "ExtensionInstallBlocklist": ["*"],
  "IncognitoModeAvailability": 1,
  "BrowserGuestModeEnabled": false,
  "PasswordManagerEnabled": false,
  "TranslateEnabled": false,
  "AutofillAddressEnabled": false,
  "AutofillCreditCardEnabled": false,
  "DefaultBrowserSettingEnabled": false,
  "DefaultNotificationsSetting": 2,
  "DefaultGeolocationSetting": 2,
  "PromotionalTabsEnabled": false,
  "MetricsReportingEnabled": false
}
EOF

# PLang in /opt/plang: runtime/ (the release), dotnet/ (what it runs on), app/ (PlangOS's goals, built)
mkdir -p $T/opt/plang
cp /hd-media/plang.tar.gz $T/var/tmp/plang.tar.gz
in-target tar -xzf /var/tmp/plang.tar.gz -C /opt/plang --no-same-owner
rm -f $T/var/tmp/plang.tar.gz
in-target chmod 755 /opt/plang /opt/plang/runtime/plang
[ -x $T/opt/plang/runtime/plang ] || { say "WARNING: plang missing, see /var/log/linstage.log on the new system"; sleep 20; }
# plangOS's two apps, where they run. Both root's, so nobody else can add or change a goal. service/ is root's alone (its
# keys and who the admin is); of screen/ the person may write only .db
mkdir -p $T/var/lib/plangos
cp -r $T/opt/plang/app/. $T/var/lib/plangos/
mkdir -p $T/var/lib/plangos/screen/.db $T/var/lib/plangos/terminal/.db
in-target chown "@@USER@@:" /var/lib/plangos/screen/.db /var/lib/plangos/terminal/.db
in-target chmod 700 /var/lib/plangos/service
# what the service starts as its screen: cage as the person, in a session of its own on the first console, its standard
# input and output left to the service (that is how the two talk). Another screen = another command here.
cat > $T/var/lib/plangos/service/screen.json <<'EOF'
{
  "command": "/usr/bin/systemd-run",
  "parameters": ["--quiet", "--pipe", "--wait", "--collect", "--unit=plangos-screen", "--uid=@@USER@@",
    "--property=PAMName=plangos", "--property=TTYPath=/dev/tty1", "--property=TTYReset=yes", "--property=TTYVHangup=yes",
    "--property=EnvironmentFile=/etc/plangos.env", "--property=WorkingDirectory=/var/lib/plangos/screen",
    "--property=StandardError=journal", "--setenv=XDG_SEAT=seat0", "--setenv=XDG_VTNR=1",
    "--setenv=DOTNET_ROOT=/opt/plang/dotnet", "--setenv=DOTNET_CLI_TELEMETRY_OPTOUT=1",
    "/usr/bin/cage", "--", "/usr/local/bin/plangos-screen"],
  "folder": "//var/lib/plangos/service"
}
EOF
# the terminal edition: plang writes on the first console itself (no cage, no browser); the console is made the person's
# for as long as the screen runs
if [ @@EDITION@@ = terminal ]; then
cat > $T/var/lib/plangos/service/screen.json <<'EOF'
{
  "command": "/usr/bin/systemd-run",
  "parameters": ["--quiet", "--pipe", "--wait", "--collect", "--unit=plangos-screen", "--uid=@@USER@@",
    "--property=TTYPath=/dev/tty1", "--property=TTYReset=yes", "--property=TTYVHangup=yes",
    "--property=ExecStartPre=+/usr/bin/chown @@USER@@ /dev/tty1", "--property=ExecStopPost=+/usr/bin/chown root /dev/tty1",
    "--property=WorkingDirectory=/var/lib/plangos/terminal", "--property=StandardError=journal",
    "--setenv=DOTNET_ROOT=/opt/plang/dotnet", "--setenv=DOTNET_CLI_TELEMETRY_OPTOUT=1",
    "/opt/plang/runtime/plang"],
  "folder": "//var/lib/plangos/service"
}
EOF
fi
@@ADMIN_PRESET@@
# inside cage: turn the picture if the panel is mounted turned, then plang. PLANGOS_ROTATE (0/90/180/270, wlr-randr's
# counting) is in /etc/plangos.env: change it there and restart plangos.service
cat > $T/usr/local/bin/plangos-screen <<'EOF'
#!/bin/sh
if [ "${PLANGOS_ROTATE:-0}" != 0 ]; then
    for output in $(wlr-randr | grep -v '^[[:space:]]' | cut -d' ' -f1); do wlr-randr --output "$output" --transform "$PLANGOS_ROTATE" >&2; done
fi
exec /opt/plang/runtime/plang
EOF
chmod 755 $T/usr/local/bin/plangos-screen

# NO SHELL: nobody gets a prompt on this machine. The person's account has no login shell, there are no login
# terminals on any console, and plang is started by the system itself. A terminal, if ever, comes through plang.
in-target usermod -s /usr/sbin/nologin "@@USER@@"
rm -f $T/home/@@USER@@/.profile $T/home/@@USER@@/.bashrc $T/home/@@USER@@/.bash_logout
for unit in getty@.service autovt@.service serial-getty@.service console-getty.service debug-shell.service ctrl-alt-del.target; do
    ln -sf /dev/null $T/etc/systemd/system/$unit
done
mkdir -p $T/etc/systemd/logind.conf.d
printf '[Login]\nNAutoVTs=0\nReserveVT=0\n' > $T/etc/systemd/logind.conf.d/plangos.conf
echo 'kernel.sysrq = 0' > $T/etc/sysctl.d/90-plangos.conf

# no administrator among the people: with no shell, sudo would only serve someone who broke in
in-target gpasswd -d "@@USER@@" sudo

# security updates by themselves, once there is a network
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > $T/etc/apt/apt.conf.d/20auto-upgrades

# plang as root: the service the admin connects to. It starts the screen (cage, plang, Chromium) as the person; when it
# ends, it is started again
printf 'XKB_DEFAULT_LAYOUT=%s\nXKB_DEFAULT_VARIANT=%s\nWLR_RENDERER=pixman\nWLR_NO_HARDWARE_CURSORS=1\n' '@@XKB@@' '@@VARIANT@@' > $T/etc/plangos.env
echo 'PLANGOS_ROTATE=@@ROTATE@@' >> $T/etc/plangos.env
# touch does not follow the picture by itself: the same turn for the touch screen (fbcon, for the text before the
# screen comes, is set with the kernel line below)
case @@ROTATE@@ in
    90)  matrix='0 1 0 -1 0 1'; fbturn=1 ;;   # both as seen on the test machine: the other values were 180 degrees off
    180) matrix='-1 0 1 0 -1 1'; fbturn=2 ;;
    270) matrix='0 -1 1 1 0 0'; fbturn=3 ;;
    *)   matrix=; fbturn= ;;
esac
if [ -n "$matrix" ]; then
    printf 'ENV{ID_INPUT_TOUCHSCREEN}=="1", ENV{LIBINPUT_CALIBRATION_MATRIX}="%s"\n' "$matrix" > $T/etc/udev/rules.d/99-plangos-touch.rules
fi
cat > $T/etc/pam.d/plangos <<'EOF'
auth     required pam_permit.so
account  required pam_unix.so
session  required pam_unix.so
session  required pam_systemd.so
EOF
cat > $T/etc/systemd/system/plangos.service <<'EOF'
[Unit]
Description=plangOS: the service and its screen
After=systemd-user-sessions.service plymouth-quit-wait.service console-setup.service
StartLimitIntervalSec=0

[Service]
WorkingDirectory=/var/lib/plangos/service
Environment=HOME=/root DOTNET_ROOT=/opt/plang/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1
ExecStartPre=-/usr/bin/systemctl reset-failed plangos-screen.service
ExecStart=/opt/plang/runtime/plang
ExecStopPost=-/usr/bin/systemctl stop plangos-screen.service
Restart=always
RestartSec=2
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
in-target systemctl enable plangos.service

# The initramfs is dracut's, not initramfs-tools': only there can systemd unlock a disk with the security chip and a PIN.
# One module of ours (crypt/) runs in it before the root file system is touched, and does two things:
#  - "Windows" restarts the machine so the firmware itself starts Windows: GRUB starting it would change what BitLocker
#    measures, and it would ask for its recovery key. If this fails, Linux just boots on.
#  - the first start encrypts the root partition (after showing a recovery key) and every start unlocks it.
mkdir -p $T/usr/lib/dracut/modules.d/90plangos $T/etc/dracut.conf.d
cp /hd-media/crypt/module-setup.sh /hd-media/crypt/plangos-boot.sh /hd-media/crypt/plangos-boot.service $T/usr/lib/dracut/modules.d/90plangos/
cp /hd-media/crypt/plangos-dracut.conf $T/etc/dracut.conf.d/plangos.conf
chmod 755 $T/usr/lib/dracut/modules.d/90plangos/module-setup.sh $T/usr/lib/dracut/modules.d/90plangos/plangos-boot.sh
chmod 644 $T/usr/lib/dracut/modules.d/90plangos/plangos-boot.service
# the TPM's rules and tmpfiles name a user and group "tss"; the packages do not make them here
in-target getent group tss >/dev/null || in-target addgroup --system tss
in-target getent passwd tss >/dev/null || in-target adduser --system --ingroup tss --no-create-home --home /var/lib/tpm --shell /usr/sbin/nologin tss
# the root partition, named by its partition id (it stays the same when the partition is encrypted)
# asked in the installer itself, where /target is a mount point (in-target's output did not come back)
rootdev=$(grep ' /target ' /proc/mounts | head -n 1 | cut -d' ' -f1)
case "$rootdev" in /dev/*) ;; *) rootdev=$(df /target | tail -n 1 | cut -d' ' -f1) ;; esac
rootpart=
[ -n "$rootdev" ] && rootpart=$(blkid -s PARTUUID -o value "$rootdev" 2>/dev/null | tr -d '\r\n ')
if [ -z "$rootpart" ] && [ -n "$rootdev" ]; then
    real=$(readlink -f "$rootdev")
    for link in /dev/disk/by-partuuid/*; do
        [ "$(readlink -f "$link")" = "$real" ] && rootpart=$(basename "$link")
    done
fi
say "root partition: device '$rootdev', partition id '$rootpart'; mounts: $(grep -c . /proc/mounts), target line: $(grep ' /target ' /proc/mounts | head -n 1)"
if [ -z "$rootpart" ]; then say "WARNING: the root partition has no partition id: the disk will not be encrypted"; sleep 20; fi
in-target dracut --force --regenerate-all || { say "WARNING: dracut failed: see /var/log/linstage.log"; sleep 20; }
cat > $T/etc/grub.d/11_plangos_windows <<'EOF'
#!/bin/sh
set -e
kernel=$(ls /boot/vmlinuz-* | sort -V | tail -n 1)
version=${kernel#/boot/vmlinuz-}
uuid=$(grub-probe --target=fs_uuid /boot)
# root= too: if the switch to Windows fails, this boot must go on into Linux, not stop in the initramfs shell
rootfs=$(grub-probe --target=fs_uuid /)
cat <<ENTRY
menuentry 'Windows' --unrestricted {
    search --no-floppy --fs-uuid --set=root $uuid
    linux $(grub-mkrelpath "$kernel") root=UUID=$rootfs ro quiet plangos.windows $GRUB_CMDLINE_LINUX
    initrd $(grub-mkrelpath "/boot/initrd.img-$version")
}
ENTRY
EOF
chmod 755 $T/etc/grub.d/11_plangos_windows

# GRUB: a menu at every startup, Debian first, then Windows. No os-prober: its Windows entry would be GRUB
# starting Windows itself.
cat >> $T/etc/default/grub <<'EOF'
GRUB_DISABLE_OS_PROBER=true
GRUB_TIMEOUT_STYLE=menu
GRUB_TIMEOUT=5
GRUB_DISABLE_RECOVERY=true
EOF
# rd.shell=0 rd.emergency=reboot: no shell from a failing initramfs either; plangos.crypt: the partition to encrypt and
# unlock; the device timeout: the start waits for the person typing the recovery key or PIN
# x-systemd.* only means something to dracut's systemd: initramfs-tools hands it to ext4, which then refuses to mount the
# root (the test machine restarted for ever, "Windows" entry included). Without dracut: a plain command line, and Windows
# started by GRUB itself (BitLocker may then ask for its key, but there is a way into Windows).
if [ -x $T/usr/bin/dracut ]; then
    echo "GRUB_CMDLINE_LINUX=\"panic=10 rd.shell=0 rd.emergency=reboot rd.luks=0${rootpart:+ plangos.crypt=$rootpart} rootflags=x-systemd.device-timeout=0\"" >> $T/etc/default/grub
else
    say "WARNING: dracut is missing: the disk will not be encrypted"; sleep 20
    echo 'GRUB_CMDLINE_LINUX="panic=10"' >> $T/etc/default/grub
    cat > $T/etc/grub.d/11_plangos_windows <<'EOF'
#!/bin/sh
cat <<'ENTRY'
menuentry 'Windows' --unrestricted {
    insmod chain
    search --no-floppy --file --set=root /EFI/Microsoft/Boot/bootmgfw.efi
    chainloader /EFI/Microsoft/Boot/bootmgfw.efi
}
ENTRY
EOF
fi
[ -n "$fbturn" ] && sed -i "s/^GRUB_CMDLINE_LINUX=\"/GRUB_CMDLINE_LINUX=\"fbcon=rotate:$fbturn /" $T/etc/default/grub
kargs='@@KARGS@@'   # what this hardware needs (see Stage-Debian.ps1)
[ -n "$kargs" ] && sed -i "s/^GRUB_CMDLINE_LINUX=\"/GRUB_CMDLINE_LINUX=\"$kargs /" $T/etc/default/grub
# no way to a shell from the menu either: choosing an entry needs nothing, changing one (or GRUB's command line)
# needs a password that is made here and kept by nobody. panic=10: a failed boot restarts instead of opening a shell.
cat > $T/var/tmp/grubpw.sh <<'EOF'
pw=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
hash=$(printf '%s\n%s\n' "$pw" "$pw" | grub-mkpasswd-pbkdf2 | grep -o 'grub\.pbkdf2\.[^ ]*')
[ -n "$hash" ] || exit 1
cat > /etc/grub.d/01_plangos_lock <<LOCK
#!/bin/sh
cat <<'GRUBCFG'
set superusers="nobody"
password_pbkdf2 nobody $hash
GRUBCFG
LOCK
chmod 700 /etc/grub.d/01_plangos_lock
EOF
in-target sh /var/tmp/grubpw.sh || { say "WARNING: the startup menu could not be locked"; sleep 20; }
rm -f $T/var/tmp/grubpw.sh
# the Linux entries stay choosable without that password
sed -i 's/^CLASS="--class gnu-linux --class gnu --class os"$/CLASS="--class gnu-linux --class gnu --class os --unrestricted"/' $T/etc/grub.d/10_linux
grep -q 'class os --unrestricted' $T/etc/grub.d/10_linux || { say "WARNING: Linux entries would ask a password; leaving the menu unlocked"; rm -f $T/etc/grub.d/01_plangos_lock; sleep 20; }

# "UEFI Firmware Settings" stays choosable too: the BIOS is open with its own key anyway, and it is the way past a menu
# whose entries fail (on the test machine it asked for a user name)
[ -f $T/etc/grub.d/30_uefi-firmware ] && sed -i "s/'uefi-firmware' {/'uefi-firmware' --unrestricted {/" $T/etc/grub.d/30_uefi-firmware

# One signed image (kernel + initrd + command line) on the boot partition. The security chip unlocks the disk only for
# an image signed by the key made here (kept on the disk, root only), so a changed kernel, initrd or command line gets
# no unlock. GRUB only chooses between it and Windows. plangos-uki is run again after every update.
cp /hd-media/crypt/plangos-uki $T/usr/local/sbin/plangos-uki
chmod 755 $T/usr/local/sbin/plangos-uki
# nothing rebuilt plangos.efi after a kernel/initrd update before this: GRUB kept booting the old image. Two hooks:
# the kernel's own postinst/postrm (a kernel package installed, reinstalled or removed), and a /boot watcher for
# everything else that can rewrite the initrd with no kernel package involved (a dracut, systemd or cryptsetup
# update). Both just call plangos-uki, which never touches the image already in place until the new one is built.
cp /hd-media/crypt/plangos-uki-hook $T/usr/local/sbin/plangos-uki-hook
chmod 755 $T/usr/local/sbin/plangos-uki-hook
mkdir -p $T/etc/kernel/postinst.d $T/etc/kernel/postrm.d
cp /hd-media/crypt/plangos-uki-hook $T/etc/kernel/postinst.d/zz-plangos-uki
cp /hd-media/crypt/plangos-uki-hook $T/etc/kernel/postrm.d/zz-plangos-uki
chmod 755 $T/etc/kernel/postinst.d/zz-plangos-uki $T/etc/kernel/postrm.d/zz-plangos-uki
cp /hd-media/crypt/plangos-uki.path /hd-media/crypt/plangos-uki.service $T/etc/systemd/system/
chmod 644 $T/etc/systemd/system/plangos-uki.path $T/etc/systemd/system/plangos-uki.service
in-target systemctl enable plangos-uki.path || say "WARNING: plangos-uki.path could not be enabled: an initrd-only update would not get a new signed image"

# the console's font: Debian's has no half blocks (▀ ▄), which the terminal edition's screens (the puffin, the QR code) are
# drawn with: the console shows ♦ for them. plangos-console is Lat15-Terminus16 with those two added (crypt/make-console-font.js).
# console-setup loads it on every console at boot; the later FONT line wins over the installer's FONTFACE/FONTSIZE.
cp /hd-media/crypt/plangos-console.psf.gz $T/usr/share/consolefonts/plangos-console.psf.gz
chmod 644 $T/usr/share/consolefonts/plangos-console.psf.gz
printf '\n# plangOS: a console font with the half blocks\nFONT="/usr/share/consolefonts/plangos-console.psf.gz"\n' >> $T/etc/default/console-setup
if in-target /usr/local/sbin/plangos-uki && [ -f $T/boot/efi/EFI/Linux/plangos.efi ]; then
    cat > $T/etc/grub.d/10_plangos_uki <<'EOF'
#!/bin/sh
set -e
espuuid=$(grub-probe --target=fs_uuid /boot/efi)
cat <<ENTRY
menuentry 'plangOS' --unrestricted {
    insmod chain
    search --no-floppy --fs-uuid --set=root $espuuid
    chainloader /EFI/Linux/plangos.efi
}
ENTRY
EOF
    chmod 755 $T/etc/grub.d/10_plangos_uki
    # the plain Linux entry would start the same kernel without the signed image (and the chip would not unlock)
    chmod 644 $T/etc/grub.d/10_linux
    say "signed boot image made"
else
    say "WARNING: the signed boot image could not be made: the plain Linux entry stays, the chip protects less"; sleep 20
fi
in-target update-grub

# Hardening, last (harden/README.md; the same lists as the cloud image): what nobody here uses goes, the setuid bits go,
# the kernel is tightened. apt, dpkg and unattended-upgrades stay with the python3 they run on: the machine updates itself.
printf '[Resolve]\nLLMNR=no\nMulticastDNS=no\n' > /tmp/90-plangos-resolved.conf
mkdir -p $T/etc/systemd/resolved.conf.d $T/etc/sysctl.d $T/etc/modprobe.d
cp /tmp/90-plangos-resolved.conf $T/etc/systemd/resolved.conf.d/90-plangos.conf
cat > $T/etc/sysctl.d/90-plangos.conf <<'EOF'
kernel.sysrq = 0
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.yama.ptrace_scope = 2
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
kernel.kexec_load_disabled = 1
EOF
# a PC may have a person at it: USB storage stays; firewire (DMA attacks) and Bluetooth (not used) go
cat > $T/etc/modprobe.d/90-plangos-blacklist.conf <<'EOF'
install firewire-core /bin/false
install firewire-ohci /bin/false
install firewire-sbp2 /bin/false
EOF
for t in apt-listchanges.timer man-db.timer; do ln -sf /dev/null $T/etc/systemd/system/$t; done
UPDATES="apt dpkg unattended-upgrades python3 python3-minimal python3.13 python3.13-minimal"
KEEP="dash bash coreutils util-linux systemd systemd-sysv udev dbus iproute2 procps kbd console-setup console-setup-linux
      ca-certificates libssl3t64 libicu76 systemd-resolved systemd-timesyncd libpam-systemd login passwd mount
      network-manager wpasupplicant cryptsetup cryptsetup-bin systemd-cryptsetup dracut dracut-core tpm2-tools tpm2-tss
      cage chromium grub-efi-amd64 grub-efi-amd64-signed shim-signed $UPDATES"
# (the installer's busybox has no xargs: tr puts one word on each line)
WANT=$(sed 's/#.*//' /hd-media/harden/remove-packages.txt | tr -s ' \t\n' '\n' | sort -u)
[ -n "$WANT" ] || say "WARNING: hardening: the list of packages to remove is empty or missing"
PURGE=""
for p in $WANT; do
    case " $UPDATES " in *" $p "*) continue ;; esac
    # chroot, not in-target: in-target sends what the command prints to the installer's log, so a pipe or $( ) would see nothing
    chroot $T dpkg-query -W -f '${Status}\n' "$p" 2>/dev/null | grep -q ' installed$' && PURGE="$PURGE $p"
done
[ -n "$PURGE" ] || say "WARNING: hardening: none of the packages on the list is installed (or the query failed)"
in-target apt-mark manual $KEEP >/dev/null 2>&1
WOULD=$(chroot $T apt-get -s purge $PURGE | sed -n 's/^Purg \([^ ]*\).*/\1/p')
BAD=""
for k in $KEEP; do echo "$WOULD" | grep -qx "$k" && BAD="$BAD $k"; done
if [ -n "$BAD" ]; then
    say "WARNING: hardening skipped: purging the list would also remove$BAD"; sleep 20
else
    # sudo refuses to go when root has no password (it guards a person who could lose admin rights); nobody logs in here
    in-target env SUDO_FORCE_REMOVE=yes DEBIAN_FRONTEND=noninteractive apt-get purge -y -qq $PURGE || say "WARNING: purging failed"
    WOULD=$(chroot $T apt-get -s autoremove --purge | sed -n 's/^Purg \([^ ]*\).*/\1/p')
    for k in $KEEP; do echo "$WOULD" | grep -qx "$k" && BAD="$BAD $k"; done
    if [ -n "$BAD" ]; then say "WARNING: autoremove skipped: it would also remove$BAD"; sleep 20
    else in-target env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y -qq; fi
    in-target apt-get clean
fi
# setuid/setgid bits off (dpkg-statoverride: an update does not put them back)
for f in $(sed 's/#.*//' /hd-media/harden/strip-setuid.txt | tr -s ' \t\n' '\n'); do
    [ -e "$T$f" ] || continue
    in-target dpkg-statoverride --list "$f" >/dev/null 2>&1 && in-target dpkg-statoverride --remove "$f" >/dev/null
    in-target dpkg-statoverride --update --add root root 0755 "$f"
done

say "done"
rm -f /hd-media/late.sh   # it holds the Wi-Fi passphrase and the staging partition is not encrypted
exit 0
'@

$TplWifi = @'
mkdir -p $T/etc/NetworkManager/system-connections
cat > $T/etc/NetworkManager/system-connections/linstage-wifi.nmconnection <<'EOF'
[connection]
id=wifi
uuid=@@UUID@@
type=wifi
autoconnect=true

[wifi]
mode=infrastructure
ssid=@@SSID_BYTES@@
@@SEC@@
[ipv4]
method=auto

[ipv6]
addr-gen-mode=default
method=auto
EOF
chmod 600 $T/etc/NetworkManager/system-connections/linstage-wifi.nmconnection
'@

$TplGrub = @'
set timeout=3
set default=0
search --no-floppy --file --set=root /linstage.id
menuentry 'Debian unattended install' {
    linux /vmlinuz auto=true locale=en_US.UTF-8 keyboard-configuration/xkb-keymap=@@XKB@@ hostname=@@HOST@@ domain= preseed/file=/hd-media/preseed.cfg iso-scan/filename=/debian.iso @@KARGS@@ --- quiet
    initrd /initrd.gz
}
'@

$TplGrubStub = @'
search --no-floppy --file --set=root /linstage.id
set prefix=($root)/boot/grub
configfile ($root)/boot/grub/grub.cfg
'@

# ================================================================ hardware report (-HardwareReport; from heilsumynd, tested on PS 5.1 on the first test machine only)
function Get-HardwareReport {
    $ErrorActionPreference = 'Continue'

    function Try-Get([scriptblock]$Block) { try { & $Block } catch { $null } }

    $os = Try-Get { Get-CimInstance Win32_OperatingSystem }
    $cs = Try-Get { Get-CimInstance Win32_ComputerSystem }
    $bios = Try-Get { Get-CimInstance Win32_BIOS }
    $board = Try-Get { Get-CimInstance Win32_BaseBoard }
    $cpu = Try-Get { Get-CimInstance Win32_Processor | Select-Object -First 1 }

    $secureBoot = Try-Get { Confirm-SecureBootUEFI }
    $firmware = if ($null -ne $secureBoot) { 'uefi' } elseif ($env:firmware_type) { $env:firmware_type.ToLower() } else { 'unknown' }
    if ($firmware -eq 'unknown') {
        $fwType = Try-Get { (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType).PEFirmwareType }
        $firmware = if ($fwType -eq 2) { 'uefi' } elseif ($fwType -eq 1) { 'bios' } else { 'unknown' }
    }

    $disks = @()
    foreach ($d in (Try-Get { Get-Disk })) {
        $phys = Try-Get { Get-PhysicalDisk | Where-Object { $_.DeviceId -eq "$($d.Number)" } | Select-Object -First 1 }
        $wmi = Try-Get { Get-CimInstance Win32_DiskDrive | Where-Object { $_.Index -eq $d.Number } | Select-Object -First 1 }
        $pnp = if ($wmi) { $wmi.PNPDeviceID } else { $null }

        $mmc = $null
        if ($pnp -match 'SD\\DISK') {
            $ctl = Try-Get { Get-PnpDevice -PresentOnly -Class SCSIAdapter | Where-Object { $_.InstanceId -match '^SD\\VID_' } | Select-Object -First 1 }
            if ($ctl -and $ctl.InstanceId -match 'VID_([0-9A-Fa-f]+)&OID_([0-9A-Fa-f]+)&PID_([^&]+)&REV_([^\\]+)') {
                $mmc = [ordered]@{ manufacturerId = $Matches[1]; oemId = $Matches[2]; product = $Matches[3]; revision = $Matches[4] }
            }
        }

        $parts = @()
        foreach ($p in (Try-Get { Get-Partition -DiskNumber $d.Number })) {
            $vol = Try-Get { $p | Get-Volume }
            $bl = if ($p.DriveLetter) { Try-Get { (Get-BitLockerVolume -MountPoint "$($p.DriveLetter):").ProtectionStatus.ToString() } } else { $null }
            $parts += [ordered]@{
                number = $p.PartitionNumber; driveLetter = "$($p.DriveLetter)"; type = "$($p.Type)"
                offsetBytes = [int64]$p.Offset; sizeBytes = [int64]$p.Size; guid = "$($p.Guid)"
                fileSystem = if ($vol) { "$($vol.FileSystem)" } else { $null }
                label = if ($vol) { "$($vol.FileSystemLabel)" } else { $null }
                isSystem = [bool]$p.IsSystem; isBoot = [bool]$p.IsBoot
                bitLocker = $bl
            }
        }

        $disks += [ordered]@{
            number = $d.Number; friendlyName = $d.FriendlyName; busType = "$($d.BusType)"
            partitionStyle = "$($d.PartitionStyle)"; sizeBytes = [int64]$d.Size
            logicalSectorSize = [int]$d.LogicalSectorSize; physicalSectorSize = [int]$d.PhysicalSectorSize
            isBoot = [bool]$d.IsBoot; isSystem = [bool]$d.IsSystem; isOffline = [bool]$d.IsOffline; isReadOnly = [bool]$d.IsReadOnly
            largestFreeExtentBytes = [int64]$d.LargestFreeExtent
            health = if ($phys) { "$($phys.HealthStatus)" } else { $null }
            mediaType = if ($phys) { "$($phys.MediaType)" } else { $null }
            pnpDeviceId = $pnp
            emmc = $mmc
            partitions = $parts
        }
    }

    $controllers = @()
    foreach ($c in (Try-Get { Get-PnpDevice -PresentOnly | Where-Object { $_.Class -in 'SDHost', 'SCSIAdapter', 'HDC', 'SYSTEM' -and $_.InstanceId -match '^PCI\\' -and $_.FriendlyName -match 'SD Host|eMMC|Storage|SATA|AHCI|NVM|Standard' } })) {
        $pci = $null
        if ($c.InstanceId -match 'VEN_([0-9A-Fa-f]{4})&DEV_([0-9A-Fa-f]{4})') { $pci = "$($Matches[1].ToLower()):$($Matches[2].ToLower())" }
        $controllers += [ordered]@{ name = $c.FriendlyName; class = "$($c.Class)"; pciId = $pci; instanceId = $c.InstanceId }
    }

    $volumes = @()
    foreach ($v in (Try-Get { Get-Volume | Where-Object { $_.DriveLetter } })) {
        $volumes += [ordered]@{ driveLetter = "$($v.DriveLetter)"; label = $v.FileSystemLabel; fileSystem = "$($v.FileSystem)"; sizeBytes = [int64]$v.Size; freeBytes = [int64]$v.SizeRemaining }
    }

    $display = $null
    $cfg = Try-Get { Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration' | Sort-Object { (Get-ItemProperty $_.PSPath).Timestamp } -Descending | Select-Object -First 1 }
    if ($cfg) {
        $src = Try-Get { Get-ItemProperty (Join-Path $cfg.PSPath '00') }
        $tgt = Try-Get { Get-ItemProperty (Join-Path $cfg.PSPath '00\00') }
        if ($src -and $tgt) {
            $display = [ordered]@{
                source = 'registry'; configuration = $cfg.PSChildName
                panelWidth = $src.'PrimSurfSize.cx'; panelHeight = $src.'PrimSurfSize.cy'
                desktopWidth = $tgt.'ActiveSize.cx'; desktopHeight = $tgt.'ActiveSize.cy'
                rotationDegrees = switch ($tgt.Rotation) { 1 { 0 } 2 { 90 } 3 { 180 } 4 { 270 } default { $null } }
                rotationRaw = $tgt.Rotation
            }
        }
    }

    $touch = @()
    foreach ($t in (Try-Get { Get-PnpDevice -PresentOnly -Class HIDClass | Where-Object { $_.FriendlyName -match 'touch' } })) {
        $ids = Try-Get { (Get-PnpDeviceProperty -InstanceId $t.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds').Data }
        $touch += [ordered]@{ name = $t.FriendlyName; instanceId = $t.InstanceId; hardwareIds = @($ids) }
    }

    $wifi = Try-Get { (netsh wlan show interfaces 2>$null | Select-String '^\s+SSID\s+:\s+(.+)$' | ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() } | Select-Object -First 1) }
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    [ordered]@{
        schema = 1
        createdUtc = (Get-Date).ToUniversalTime().ToString('o')
        powershell = "$($PSVersionTable.PSVersion)"
        isAdministrator = $isAdmin
        os = [ordered]@{ caption = if ($os) { $os.Caption } else { $null }; build = if ($os) { $os.BuildNumber } else { $null }; architecture = if ($os) { $os.OSArchitecture } else { $null } }
        firmware = [ordered]@{ type = $firmware; secureBoot = $secureBoot }
        bios = [ordered]@{ vendor = if ($bios) { $bios.Manufacturer } else { $null }; version = if ($bios) { $bios.SMBIOSBIOSVersion } else { $null }; releaseDate = if ($bios) { "$($bios.ReleaseDate)" } else { $null } }
        system = [ordered]@{
            manufacturer = if ($cs) { $cs.Manufacturer } else { $null }; model = if ($cs) { $cs.Model } else { $null }
            boardManufacturer = if ($board) { $board.Manufacturer } else { $null }; boardProduct = if ($board) { $board.Product } else { $null }
            ramBytes = if ($cs) { [int64]$cs.TotalPhysicalMemory } else { $null }
        }
        cpu = [ordered]@{ name = if ($cpu) { $cpu.Name } else { $null }; cores = if ($cpu) { $cpu.NumberOfCores } else { $null }; family = if ($cpu) { $cpu.Description } else { $null } }
        wifiSsid = $wifi
        display = $display
        touch = $touch
        controllers = $controllers
        disks = $disks
        volumes = $volumes
    }
}


# ================================================================ main
if ($HardwareReport) { Get-HardwareReport | ConvertTo-Json -Depth 8; return }
if ($AnswersOnly -and ($Cleanup -or $Reboot)) { throw '-AnswersOnly changes nothing: it does not go with -Cleanup or -Reboot.' }
if (-not $AnswersOnly -and -not (Test-Admin)) { throw 'Run as Administrator.' }

if ($Cleanup) {
    if (Test-Path $StateFile) {
        $g = (Get-Content $StateFile -Raw).Trim()
        try { Run-Bcd @('/delete', $g) | Out-Null } catch { Write-Warning $_ }
        Remove-Item $StateFile
    }
    $vol = Get-Volume | Where-Object { $_.FileSystemLabel -eq $Label -and $_.DriveLetter } | Select-Object -First 1
    if ($vol) {
        $dl = $vol.DriveLetter
        if (-not (Test-Path "${dl}:\linstage.id")) { throw "Volume ${dl}: is labelled $Label but has no linstage.id marker; not touching it." }
        Remove-Partition -DriveLetter $dl -Confirm:$false
        Update-HostStorageCache
        $max = (Get-PartitionSupportedSize -DriveLetter $SourceDrive).SizeMax
        if ($max -gt (Get-Partition -DriveLetter $SourceDrive).Size) { Resize-Partition -DriveLetter $SourceDrive -Size $max }
        Write-Host "Removed staging partition; $($SourceDrive): extended into the freed space (Linux's partition, if installed, is untouched)."
    } else {
        Write-Host 'No staging volume found (already removed?).'
    }
    return
}

# ---- payload + self-tests (before touching anything)
if ($AnswersOnly) {
    $suite = 'trixie'   # no payload is read, and of the disk only its free space
    $free = (New-Object IO.DriveInfo $SourceDrive).AvailableFreeSpace
    $maxLinuxGB = [int][math]::Floor(($free - ([int64]$KeepFreeGB * 1GB) - 2GB) / 1GB)
    Write-Host ("`n{0}: has {1:N1} GB free. Keeping {2} GB free in Windows, Linux could get at most {3} GB (an estimate; the real run asks Windows how far it can shrink)." -f $SourceDrive, ($free / 1GB), $KeepFreeGB, [math]::Max(0, $maxLinuxGB))
} else {
foreach ($f in 'debian.iso', 'vmlinuz', 'initrd.gz', 'packages.txt', 'MANIFEST', 'repo\Release', 'repo\Packages.gz', 'EFI\boot\bootx64.efi', 'boot\grub', 'desktop\desktop.html', 'desktop\plang.png', 'crypt\plangos-boot.sh', 'crypt\plangos-boot.service', 'crypt\module-setup.sh', 'crypt\plangos-dracut.conf', 'crypt\plangos-uki', 'crypt\plangos-uki-hook',
    'crypt\plangos-uki.path', 'crypt\plangos-uki.service', 'crypt\plangos-console.psf.gz', 'harden\remove-packages.txt', 'harden\strip-setuid.txt', 'plang.tar.gz') {
    if (-not (Test-Path (Join-Path $Payload $f))) { throw "Payload incomplete: missing $f in $Payload (run build-payload.sh)" }
}
if ((Get-Item (Join-Path $Payload 'debian.iso')).Length -ge 4GB) { throw 'ISO >= 4GB: does not fit on FAT32.' }
$mf = @{}
Get-Content (Join-Path $Payload 'MANIFEST') | ForEach-Object { if ($_ -match '^(\w+)=(.*)$') { $mf[$Matches[1]] = $Matches[2] } }
$suite = $mf['suite']}

if ([LinStage.Crypto]::Sha512Crypt('Hello world!', 'saltstring') -ne '$6$saltstring$svn8UoSVapNtMuq1ukKS4tPQd8iKwSMHWjl/O817G3uBnIFNjnQJuesI68u4OTLiBFdcbYEdFCoEOfaS35inz1') { throw 'sha512-crypt self-test FAILED; refusing to continue.' }

# ---- preflight
if (-not $AnswersOnly) {
try { $sb = Confirm-SecureBootUEFI } catch { throw 'Not booted in UEFI mode; this script is UEFI-only.' }
if ($sb) { Write-Warning 'Secure Boot is ON. Debian signed shim/grub/kernel should boot; if the firmware refuses, disable Secure Boot for the test.' }
if (Get-Volume | Where-Object { $_.FileSystemLabel -eq $Label }) { throw "A volume labelled $Label already exists. Run -Cleanup first." }

$cpart = Get-Partition -DriveLetter $SourceDrive
$disk = Get-Disk -Number $cpart.DiskNumber
if ($disk.PartitionStyle -ne 'GPT') { throw "Disk $($disk.Number) is not GPT." }
if ($disk.LargestFreeExtent -gt 1GB) {
    throw ("Disk $($disk.Number) already has {0:N1} GB unallocated. The installer would pick the largest free region, which might not be the one this script makes. Delete/merge that space first." -f ($disk.LargestFreeExtent / 1GB))
}
$blOn = $false
try { $blOn = ((Get-BitLockerVolume -MountPoint "${SourceDrive}:").ProtectionStatus -eq 'On') } catch { Write-Warning "Could not read BitLocker state; if ${SourceDrive}: is encrypted, use -SuspendBitLocker." }
if ($blOn -and -not $SuspendBitLocker) { throw "BitLocker is ON for ${SourceDrive}:. Have your recovery key ready and re-run with -SuspendBitLocker." }

# ---- sizing
$sum = (Get-ChildItem $Payload -Recurse -File -Force | Measure-Object Length -Sum).Sum
$stageBytes = [int64]([math]::Ceiling(($sum * 1.05 + 300MB) / 1GB)) * 1GB
if ($stageBytes -lt 2GB) { $stageBytes = 2GB }
$sup = Get-PartitionSupportedSize -DriveLetter $SourceDrive
$csize = [int64]$cpart.Size          # plain int64: UInt64 subtraction can overflow
$smin = [int64]$sup.SizeMin
$maxLinuxGB = [int][math]::Floor(($csize - $smin - ([int64]$KeepFreeGB * 1GB) - $stageBytes) / 1GB)
Write-Host ("`n{0}: is {1:N1} GB, can shrink to {2:N1} GB. Staging partition needs {3} GB; keeping {4} GB free in Windows." -f $SourceDrive, ($csize / 1GB), ($smin / 1GB), ($stageBytes / 1GB), $KeepFreeGB)
if ($maxLinuxGB -lt 8) { throw "Only $maxLinuxGB GB could be given to Linux (need >= 8). Free up space in Windows / disable hibernation+pagefile and retry." }
}

# ---- defaults from Windows
$c = Get-Culture
if ($c.Name -match '^([a-z]{2,3})-([A-Z]{2})$') { $lang = $Matches[1]; $country = $Matches[2] }
else { $lang = $c.TwoLetterISOLanguageName; try { $country = [Globalization.RegionInfo]::CurrentRegion.TwoLetterISORegionName } catch { $country = 'US' } }
$xk = Get-XkbLayout

# ---- everything Windows knows is taken, not asked; a question only where nothing is found
$locale = "{0}_{1}.UTF-8" -f $lang, $country
while ($locale -cnotmatch '^[a-z]{2,3}_[A-Z]{2}\.UTF-8$') { $locale = Ask 'Locale (like is_IS.UTF-8)' 'en_US.UTF-8' }
if ($locale -cmatch '^([a-z]{2,3})_([A-Z]{2})') { $lang = $Matches[1]; $country = $Matches[2] }
$xkb = $xk[0]; $xkbVar = $xk[1]
if (-not $xkb) { $xkb = Ask 'Keyboard layout (xkb code); the Windows one is not known to this script' 'us' }
$tz = Get-IanaTimeZone
if (-not $tz) { $tz = Ask 'Timezone (IANA); it could not be read from Windows' 'UTC' }
$hostName = ($env:COMPUTERNAME.ToLower() -replace '[^a-z0-9-]', '').Trim('-')
while ($hostName -notmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$') { $hostName = Ask 'Hostname' 'debian' }
$user = ($env:USERNAME.ToLower() -replace '[^a-z0-9_-]', '')
while ($user -notmatch '^[a-z_][a-z0-9_-]{0,30}$') { $user = Ask 'Linux username (a-z 0-9 _ -)' 'user' }
$wifi = Get-WindowsWifi

Write-Host "`n--- Questions ---"
$linuxGB = 0
if ($maxLinuxGB -lt 8) {   # only -AnswersOnly gets here: the real run has stopped above
    $linuxGB = 8
    Write-Warning "Not enough room for Linux (at least 8 GB): free up space on ${SourceDrive}: before a real install. Using 8 GB for this test."
}
if ($requestedLinuxGB -gt 0) {
    if ($requestedLinuxGB -lt 8 -or ($requestedLinuxGB -gt $maxLinuxGB -and $maxLinuxGB -ge 8)) { throw "-LinuxGB ${requestedLinuxGB} must be 8..${maxLinuxGB} on this disk." }
    $linuxGB = $requestedLinuxGB
}
$suggest = (@(16, 32, 64, 128) | Where-Object { $_ -lt $maxLinuxGB }) -join ', '
while ($linuxGB -lt 8 -or $linuxGB -gt $maxLinuxGB -and $maxLinuxGB -ge 8) {
    $t = Ask ("GB of disk space for Linux (8..$maxLinuxGB" + $(if ($suggest) { "; for example $suggest" }) + ')') ([math]::Min(32, $maxLinuxGB))
    if (-not [int]::TryParse($t, [ref]$linuxGB)) { $linuxGB = 0 }
}
$pw = ''
if ($PasswordFile) {
    # read once, then the file is gone: the password is never on the command line
    if (-not (Test-Path -LiteralPath $PasswordFile)) { throw "-PasswordFile $PasswordFile does not exist." }
    $pw = ([IO.File]::ReadAllText($PasswordFile) -split "`r?`n")[0]
    Remove-Item -LiteralPath $PasswordFile -Force
    if ($pw.Length -lt 1) { throw '-PasswordFile: the first line is empty.' }
}
while (-not $PasswordFile) {
    $pw = Read-Secret "New password for the Linux user '$user'"
    if ($pw.Length -lt 1) { Write-Host 'Empty password not allowed.'; continue }
    if ($pw -ceq (Read-Secret 'Repeat password')) { break }
    Write-Host 'Passwords differ.'
}
# WiFi: the network Windows is on, its key from Windows; asked only when Windows won't give it
$ssid = $wifi.Ssid
$psk = ''
if ($NoWifi) { $ssid = '' }
if ($ssid -and $wifi.Key -ne '') {          # '' = an open network: no key
    $wp = $wifi.Key
    if ($null -eq $wp -and $WifiPassphraseFile) {
        if (-not (Test-Path -LiteralPath $WifiPassphraseFile)) { throw "-WifiPassphraseFile $WifiPassphraseFile does not exist." }
        $wp = ([IO.File]::ReadAllText($WifiPassphraseFile) -split "`r?`n")[0]
        Remove-Item -LiteralPath $WifiPassphraseFile -Force
    }
    if ($null -eq $wp -and ($Yes -or $PasswordFile)) { throw "Windows did not give the WiFi passphrase for '$ssid' and there is no keyboard: use -WifiPassphraseFile <file> or -NoWifi." }
    while ($true) {
        if ($null -eq $wp) { $wp = Read-Secret "WiFi passphrase for '$ssid' (Windows did not give it; - = no WiFi)" }
        if ($wp -eq '-' -or $wp -eq '') { $ssid = ''; break }
        if ($wp -match '^[0-9a-fA-F]{64}$') { $psk = $wp.ToLower(); break }
        # the passphrase itself, not the 64-hex key made from it: WPA3 (also mixed WPA2/WPA3 networks) cannot use that.
        # Escaped for NetworkManager's key file: a backslash, and a leading space (it would be dropped).
        if ($wp.Length -ge 8 -and $wp.Length -le 63) { $psk = $wp.Replace('\', '\\'); if ($psk.StartsWith(' ')) { $psk = '\s' + $psk.Substring(1) }; break }
        Write-Host 'WPA passphrase must be 8-63 characters (or 64 hex).'
        $wp = $null
    }
}
$wp = $null; $wifi = $null
if ($AnswersOnly -and $psk) { $psk = '0' * 64; Write-Host 'WiFi key found; not written in -AnswersOnly mode.' }
$hash = [LinStage.Crypto]::Sha512Crypt($pw, [LinStage.Crypto]::RandomSalt(16))
$pw = $null

# ---- plan
Write-Host "`n=== PLAN ==="
if (-not $AnswersOnly) { Write-Host ("Disk {0}: shrink {1}: by {2} GB ({3} GB Linux + {4} GB staging), create FAT32 '{5}', copy {6:N0} MB payload" -f $disk.Number, $SourceDrive, ($linuxGB + $stageBytes / 1GB), $linuxGB, ($stageBytes / 1GB), $Label, ($sum / 1MB)) }
Write-Host "Locale $locale | keyboard $xkb$(if ($xkbVar) { '/' + $xkbVar }) | tz $tz | host $hostName | user $user | wifi $(if ($ssid) { $ssid } else { '(none)' })"
Write-Host ("Installer {0} at partitioning: {1}" -f $(if ($NoConfirm) { 'will NOT pause' } else { 'will PAUSE' }), 'Linux goes only into the free region after the staging partition; Windows ESP reused.')
Write-Host 'Fast Startup/hibernation will be turned off (powercfg /h off).'

# ---- generate files
$confirmBlock = if ($NoConfirm) {
@'
# no answer to "write a new partition table?": nothing here should ever ask it, and if it is asked, stop there
d-i partman/choose_partition select finish
d-i partman/confirm boolean true
d-i partman/confirm_nooverwrite boolean true
'@
} else { '# (partman confirmation left interactive: installer pauses before writing the partition table)' }

$wifiBlock = ''
if ($ssid) {
    $ssidBytes = (([Text.Encoding]::UTF8.GetBytes($ssid) | ForEach-Object { $_.ToString() }) -join ';') + ';'
    $sec = ''
    if ($psk) { $sec = "`n[wifi-security]`nkey-mgmt=wpa-psk`npsk=$psk`n" }
    $wifiBlock = Fill $TplWifi @{ UUID = [guid]::NewGuid().ToString(); SSID_BYTES = $ssidBytes; SEC = $sec }
}

$vars = @{
    LOCALE = $locale; LANG = $lang; COUNTRY = $country; XKB = $xkb; VARIANT = $xkbVar; HOST = $hostName; TZ = $tz
    USER = $user; HASH = $hash; PARTMAN_CONFIRM = $confirmBlock
}
$preseed = Fill $TplPreseed $vars
$early = Fill $TplEarly @{ NEED_MIB = [int][math]::Floor($linuxGB * 1024 * 0.9); STAGE_GUID = '' }   # the staging partition's id is put in once it exists
# the admin the machine is installed with (public values: an identity and an address, nothing secret). The service reads
# admin-preset.json: it calls the address, and admits that identity when it connects.
$adminBlock = ''
if ($AdminIdentity -or $AdminAddress) {
    if (-not ($AdminIdentity -and $AdminAddress)) { throw "-AdminIdentity and -AdminAddress go together." }
    if ($AdminAddress -notmatch '^[0-9a-f]{64}$') { throw "-AdminAddress is the admin's iroh address: 64 hex letters." }
    if ($AdminIdentity -notmatch '^[A-Za-z0-9+/]{43}=$') { throw "-AdminIdentity is the admin's identity: 44 characters of base64." }
    $adminBlock = "cat > `$T/var/lib/plangos/service/admin-preset.json <<'EOF'`n{`"identity`": `"$AdminIdentity`", `"address`": `"$AdminAddress`"}`nEOF`nchmod 600 `$T/var/lib/plangos/service/admin-preset.json"
}
$late = $TplLate.Replace('@@WIFI@@', $wifiBlock).Replace('@@ADMIN_PRESET@@', $adminBlock)
# A tablet's panel is often built upright and turned by Windows: Linux needs telling. Windows' degrees become the
# compositor's transform (the other way round): Windows 270 = wlr 90.
$winRotate = $Rotate
if ($winRotate -lt 0) { $winRotate = 0; try { $d = (Get-HardwareReport).display; if ($d -and $d.rotationDegrees) { $winRotate = [int]$d.rotationDegrees } } catch { } }
$turn = (360 - $winRotate) % 360
if ($turn) { Write-Host "Screen: Windows turns it $winRotate degrees; the new system will do the same." }
# Hardware that needs a kernel option, by PCI id: for the installer and for the installed system.
#  8086:4dc4 (Intel Jasper Lake eMMC): in HS400 the first test machine's writes failed ("running CQE recovery", I/O errors)
#  until HS400 was off. This is the driver's own switch for its quirks, and it REPLACES them: 0x108 is what the driver
#  sets for this controller (Linux 6.12: preset values broken 0x8, stop with TC 0x100) without "has HS400" (0x800), so the
#  chip runs HS200 and no BIOS setting needs changing.
$kernelFixes = @{ '8086:4dc4' = 'sdhci.debug_quirks2=0x108' }
$kargs = @()
try { foreach ($c in (Get-HardwareReport).controllers) { if ($c.pciId -and $kernelFixes.ContainsKey($c.pciId.ToLower())) { $kargs += $kernelFixes[$c.pciId.ToLower()] } } } catch { }
$kargs = ($kargs | Sort-Object -Unique) -join ' '
if ($kargs) { Write-Host "This hardware needs: $kargs" }
# the radio rules of the country the machine is in: Windows' "Country or region" (not the display language's country)
$wifiCountry = try { (Get-ItemProperty 'HKCU:\Control Panel\International\Geo' -ErrorAction Stop).Name } catch { $null }
if ("$wifiCountry" -notmatch '^[A-Za-z]{2}$') { $wifiCountry = $country }
$wifiCountry = $wifiCountry.ToUpper()
$late = Fill $late @{ SUITE = $suite; HOST = $hostName; COUNTRY = $country; USER = $user; LOCALE = $locale; XKB = $xkb; VARIANT = $xkbVar; ROTATE = "$turn"; KARGS = $kargs; WIFICOUNTRY = $wifiCountry; EDITION = $Edition }
$grub = Fill $TplGrub @{ HOST = $hostName; XKB = $xkb; KARGS = $kargs }   # the installer asks for these before it reads the preseed

function Write-Generated([string]$root) {
    Write-Lf (Join-Path $root 'preseed.cfg') $preseed
    Write-Lf (Join-Path $root 'early.sh') $early
    Write-Lf (Join-Path $root 'late.sh') $late
    Write-Lf (Join-Path $root 'boot\grub\grub.cfg') $grub
    Write-Lf (Join-Path $root 'EFI\boot\grub.cfg') $TplGrubStub
    Write-Lf (Join-Path $root 'EFI\debian\grub.cfg') $TplGrubStub
    Write-Lf (Join-Path $root 'linstage.id') 'linstage'
}

if ($AnswersOnly) {   # ends here: nothing below this runs
    $out = Join-Path $PSScriptRoot 'answers-out'
    Write-Generated $out
    Write-Lf (Join-Path $out 'answers.txt') "linuxGB=$linuxGB`nhostname=$hostName`nuser=$user`nlocale=$locale`nkeyboard=$xkb`nvariant=$xkbVar`ntimezone=$tz`ncountry=$country`nwifi=$ssid`n"
    Write-Host "`nANSWERS ONLY: nothing was changed. The files are in $out"
    return
}

if ($DryRun) {
    $out = Join-Path $PSScriptRoot 'dryrun-out'
    Write-Generated $out
    Write-Host "`nDRY RUN: nothing was changed. Generated files are in $out (review preseed.cfg, early.sh, late.sh, boot\grub\grub.cfg)."
    return
}

if (-not $Yes) {
    if ((Read-Host "`nType YES to modify disk $($disk.Number)") -ne 'YES') { Write-Host 'Aborted.'; return }
}

# ---- do it
$linuxBytes = [int64]$linuxGB * 1GB
try {
    powercfg /h off | Out-Null
    if ($blOn) { Suspend-BitLocker -MountPoint "${SourceDrive}:" -RebootCount 3 | Out-Null }

    Write-Host 'Shrinking...'
    Resize-Partition -DriveLetter $SourceDrive -Size ([uint64]($csize - $linuxBytes - $stageBytes))
    $cp2 = Get-Partition -DriveLetter $SourceDrive
    $off = [uint64]([math]::Ceiling(([int64]$cp2.Offset + [int64]$cp2.Size) / 1MB)) * 1MB

    Write-Host 'Creating staging partition...'
    $np = New-Partition -DiskNumber $disk.Number -Offset $off -Size $stageBytes -AssignDriveLetter
    $np | Format-Volume -FileSystem FAT32 -NewFileSystemLabel $Label -Confirm:$false | Out-Null
    $dl = (Get-Partition -DiskNumber $disk.Number -PartitionNumber $np.PartitionNumber).DriveLetter
    if (-not $dl) { throw 'Staging partition has no drive letter.' }

    Write-Host "Copying payload to ${dl}: ..."
    robocopy $Payload "${dl}:\" /E /NFL /NDL /NP /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed ($LASTEXITCODE)" }
    # the id of the staging partition (GPT partition GUID, lower case, no braces) goes into early.sh
    $stageGuid = ((Get-Partition -DiskNumber $disk.Number -PartitionNumber $np.PartitionNumber).Guid -replace '[{}]', '').ToLower()
    if ($stageGuid -notmatch '^[0-9a-f-]{36}$') { throw "Could not read the partition id of the staging partition ($stageGuid)." }
    $early = $early -replace '(?m)^WANT_GUID=.*$', "WANT_GUID=$stageGuid"
    Write-Generated "${dl}:\"

    Write-Host 'Adding one-time boot entry...'
    $o = Run-Bcd @('/copy', '{bootmgr}', '/d', 'Debian unattended install')
    if ($o -match '\{[0-9a-fA-F-]{36}\}') { $guid = $Matches[0] } else { throw "Could not parse bcdedit output: $o" }
    Run-Bcd @('/set', $guid, 'device', "partition=${dl}:") | Out-Null
    Run-Bcd @('/set', $guid, 'path', '\EFI\boot\bootx64.efi') | Out-Null
    Run-Bcd @('/set', '{fwbootmgr}', 'bootsequence', $guid) | Out-Null
    Set-Content -Path $StateFile -Value $guid
} catch {
    Write-Warning "Failed: $_"
    Write-Warning 'State may be partially changed. Run  .\Stage-Debian.ps1 -Cleanup  to undo, or fix in Disk Management.'
    throw
}

Write-Host "`nStaged on ${dl}:. The next boot goes to the Debian installer once; Windows stays the default otherwise."
Write-Host "If the firmware ignores the entry, use its one-time boot menu and pick the internal disk's 'Debian unattended install' / the LINSTAGE partition."
Write-Host 'After Debian is installed, boot Windows and run:  .\Stage-Debian.ps1 -Cleanup'
if ($Reboot) { Restart-Computer -Force }
