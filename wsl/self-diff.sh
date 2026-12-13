#!/bin/sh
# what the bot changed in itself since this version was installed, as one diff on stdout: for taking it into the
# source before an update replaces it. Only its own program files: never a database, a build or the person's apps
S=${1:-/system/shipped}
[ -d "$S" ] || { echo "no copy of what was installed in $S" >&2; exit 1; }
cd "${2:-/}" || exit 1
{
    (cd "$S" && find . -type f -not -path '*/.*')
    # screen.json is the person's own setting (control on/off and the host's identity), not the bot's program
    find . -maxdepth 1 -type f \( -name '*.goal' -o -name '*.llm' -o -name '*.cs' -o -name '*.json' -o -name '*.md' \) ! -name screen.json
    find ./tools ./ui ./patterns ./templates ./docs -type f -not -path '*/.*' 2>/dev/null
} | sort -u | while IFS= read -r f; do
    diff -uN --label "installed/${f#./}" --label "now/${f#./}" "$S/${f#./}" "$f"
done
exit 0
