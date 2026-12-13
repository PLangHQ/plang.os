#!/bin/sh
# self-carry.sh <diff> [root] - after an update: the changes the bot made in itself (the diff of /system/self-diff, taken
# before the update) are put on the new files. Only text the plang runtime does not build: pages, texts, json, pictures.
# A changed .goal or .cs would need a build (the built steps belong to the new source), so those stay in the diff and are
# listed in <diff>.skipped: the source takes them in. A change already in the new version is skipped; one that does not fit
# is not applied and stays in <diff>.rejects. Nothing is overwritten: the bot's old files are in the backup
D=${1:?the self-diff}
R=${2:-/}
[ -s "$D" ] || exit 0
# a file the bot or the person made (it was not installed: its diff starts "@@ -0,0 ") stays where it is: it is not in the new
# version, so there is nothing to put it on (patching it onto itself wrote its text twice)
awk 'function flush() { if (block != "" && keep && !fresh) printf "%s", block; block = ""; fresh = 0 }
     /^--- installed\//{ flush(); keep = ($2 ~ /\.(html|llm|json|svg|md|txt|css|js)$/) }
     { block = block $0 "\n" }
     /^@@ -0,0 /{ fresh = 1 }
     END { flush() }' "$D" > "$D.carry"
awk 'function flush() { if (name != "" && !fresh && name !~ /\.(html|llm|json|svg|md|txt|css|js)$/) print name; name = ""; fresh = 0 }
     /^--- installed\//{ flush(); name = $2 }
     /^@@ -0,0 /{ fresh = 1 }
     END { flush() }' "$D" > "$D.skipped"
[ -s "$D.skipped" ] || rm -f "$D.skipped"
if [ -s "$D.carry" ]; then
    (cd "$R" && patch -p1 -N -s --no-backup-if-mismatch -r "$D.rejects" < "$D.carry" > "$D.log" 2>&1)
fi
rm -f "$D.carry"
[ ! -s "$D.rejects" ] || echo "self-carry: some changes of the bot did not fit the new version: $D.rejects" >&2
[ ! -s "$D.skipped" ] || echo "self-carry: changes to goals/code are not carried, the source must take them in: $D.skipped" >&2
exit 0
