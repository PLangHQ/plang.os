#!/bin/sh
# self-carry.sh <diff> [root] - after an update: the changes the bot made in itself (the diff of /system/self-diff, taken
# before the update) are put on the new files. Only text the plang runtime does not build: pages, texts, json, pictures.
# A changed .goal or .cs would need a build (the built steps belong to the new source), so those stay in the diff and are
# listed in <diff>.skipped: the source takes them in. A change already in the new version is skipped; one that does not fit
# is not applied and stays in <diff>.rejects. Nothing is overwritten: the bot's old files are in the backup
D=${1:?the self-diff}
R=${2:-/}
[ -s "$D" ] || exit 0
awk '/^--- installed\//{ keep = ($2 ~ /\.(html|llm|json|svg|md|txt|css|js)$/) } keep { print }' "$D" > "$D.carry"
awk '/^--- installed\//{ if ($2 !~ /\.(html|llm|json|svg|md|txt|css|js)$/) print $2 }' "$D" > "$D.skipped"
[ -s "$D.skipped" ] || rm -f "$D.skipped"
if [ -s "$D.carry" ]; then
    (cd "$R" && patch -p1 -N -s --no-backup-if-mismatch -r "$D.rejects" < "$D.carry" > "$D.log" 2>&1)
fi
rm -f "$D.carry"
[ ! -s "$D.rejects" ] || echo "self-carry: some changes of the bot did not fit the new version: $D.rejects" >&2
[ ! -s "$D.skipped" ] || echo "self-carry: changes to goals/code are not carried, the source must take them in: $D.skipped" >&2
exit 0
