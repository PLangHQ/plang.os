#!/bin/sh
# self-carry.sh <diff> [root] - after an update: the changes the bot made in itself (the diff of /system/self-diff, taken
# before the update) are put on the new files. Only text the plang runtime does not build: pages, texts, json, pictures.
# A changed .goal or .cs would need a build (the built steps belong to the new source), so those stay in the diff and are
# listed in <diff>.skipped: the source takes them in. A change already in the new version is skipped; one that does not fit
# is not applied and stays in <diff>.rejects. Nothing is overwritten: the bot's old files are in the backup
D=${1:?the self-diff}
R=${2:-/}
[ -s "$D" ] || exit 0
# files whose changes the package ALREADY holds (merged into it by hand against the bot's files: self-merged.txt beside this script, one
# path a line, e.g. screen/home.js): the diff, taken against an older base, would put them on a second time. They are left out here;
# the bot's old copies are in the backup like all of them
M=${3:-$(dirname "$0")/self-merged.txt}
if [ -s "$M" ]; then
    awk -v list="$M" 'BEGIN { while ((getline l < list) > 0) skip[l] = 1 }
         function flush() { if (block != "" && !drop) printf "%s", block; block = "" }
         /^--- installed\//{ flush(); f = $2; sub("^installed/", "", f); drop = (f in skip) }
         { block = block $0 "\n" }
         END { flush() }' "$D" > "$D.fil"
    [ -s "$D.fil" ] || { rm -f "$D.fil"; exit 0; }
    SRC="$D.fil"
else
    SRC="$D"
fi
# a file the bot or the person made (it was not installed: its diff starts "@@ -0,0 ") stays where it is: it is not in the new
# version, so there is nothing to put it on (patching it onto itself wrote its text twice)
awk 'function flush() { if (block != "" && keep && !fresh) printf "%s", block; block = ""; fresh = 0 }
     /^--- installed\//{ flush(); keep = ($2 ~ /\.(html|llm|json|svg|md|txt|css|js)$/) }
     { block = block $0 "\n" }
     /^@@ -0,0 /{ fresh = 1 }
     END { flush() }' "$SRC" > "$D.carry"
awk 'function flush() { if (name != "" && !fresh && name !~ /\.(html|llm|json|svg|md|txt|css|js)$/) print name; name = ""; fresh = 0 }
     /^--- installed\//{ flush(); name = $2 }
     /^@@ -0,0 /{ fresh = 1 }
     END { flush() }' "$SRC" > "$D.skipped"
[ -s "$D.skipped" ] || rm -f "$D.skipped"
if [ -s "$D.carry" ]; then
    (cd "$R" && patch -p1 -N -s --no-backup-if-mismatch -r "$D.rejects" < "$D.carry" > "$D.log" 2>&1)
fi
rm -f "$D.carry" "$D.fil"
# a hunk that does not fit because the new version already has its lines (the source took the change in) is not a loss: a
# rejected hunk counts only when one of its added lines is missing from the new file
if [ -s "$D.rejects" ]; then
    # what is left in the rejects file is only the hunks that are really missing, each under its file header
    awk -v root="$R" '
        function check(   line, found, i) {
            if (file == "" || hunk == "") return
            for (i = 1; i <= nadd; i++) {
                found = 0
                while ((getline line < (root "/" file)) > 0) if (line == add[i]) { found = 1; break }
                close(root "/" file)
                if (!found) {
                    if (shown != file) { printf "--- %s\n+++ %s\n", file, file; shown = file }
                    printf "%s", hunk
                    return
                }
            }
        }
        /^--- /      { check(); hunk = ""; nadd = 0; next }
        /^\+\+\+ /   { file = $2; next }
        /^@@/        { check(); hunk = $0 "\n"; nadd = 0; next }
        { hunk = hunk $0 "\n" }
        /^\+/        { add[++nadd] = substr($0, 2) }
        END          { check() }' "$D.rejects" > "$D.rejects.left"
    mv "$D.rejects.left" "$D.rejects"
    [ -s "$D.rejects" ] || rm -f "$D.rejects"
fi
[ ! -s "$D.rejects" ] || echo "self-carry: some changes of the bot did not fit the new version: $D.rejects" >&2
[ ! -s "$D.skipped" ] || echo "self-carry: changes to goals/code are not carried, the source must take them in: $D.skipped" >&2
exit 0
