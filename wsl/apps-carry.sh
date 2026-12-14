#!/bin/sh
# apps-carry.sh <package apps folder> <running apps folder, /app> <shipped copy, /system/shipped-apps> <backup folder>
# An update brings the apps of the package (the browser, the mail) over /app. A file the bot or the person changed in place is NOT
# overwritten any more (12-14: the bot's change to the browser's tabs was overwritten and lost):
#   - a file the running app changed since the last package, and the package has not changed it: kept (the package's copy is the old one)
#   - changed on both sides: the running file is kept, the package's version is saved as <backup>/conflicts/<path> and listed in
#     <backup>/conflicts.txt (update-check warns: someone merges them)
#   - not changed: the package's file is put there
#   - no shipped copy yet (the first update with this script): a file that differs is saved in <backup>/before/<path>, then the
#     package's is put there (what was there is never lost)
# The shipped copy becomes the package's apps after the update. Databases, builds' downloads and profiles are not touched here
P=${1:?package apps}
R=${2:?running apps}
S=${3:?shipped copy}
B=${4:?backup folder}
mkdir -p "$R" "$S"
conflicts=0
kept=0
(cd "$P" && find . -type f -not -path '*/.db/*' -not -path '*/download/*' -not -path '*/.profile/*') | while IFS= read -r f; do
    f=${f#./}
    new="$P/$f"; run="$R/$f"; old="$S/$f"
    mkdir -p "$(dirname "$run")"
    if [ ! -f "$run" ]; then
        cp -p "$new" "$run"
    elif cmp -s "$run" "$new"; then
        :
    elif [ -f "$old" ]; then
        if cmp -s "$run" "$old"; then
            cp -p "$new" "$run"                                  # the running one is the old package's: not changed in place
        elif cmp -s "$new" "$old"; then
            echo "kept (changed in place, the package did not change it): $f"
        else
            mkdir -p "$B/conflicts/$(dirname "$f")" && cp -p "$new" "$B/conflicts/$f"
            echo "$f" >> "$B/conflicts.txt"
            echo "kept, the package's version saved (changed on both sides): $f"
        fi
    else
        mkdir -p "$B/before/$(dirname "$f")" && cp -p "$run" "$B/before/$f"
        cp -p "$new" "$run"
        echo "$f saved in $B/before, the package's put there (no shipped copy yet)"
    fi
done
# the shipped copy: what this package brought
rm -rf "$S" && mkdir -p "$S" && cp -a "$P"/. "$S"/
exit 0
