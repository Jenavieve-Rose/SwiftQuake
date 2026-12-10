#!/bin/zsh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The 2.0 wire golden (chunk 11.3): what the classic engine puts on the wire, pinned before any protocol code is
# generalised. One line per retail demo (the client's parse of it), the e1m1 encounter and every campaign level of
# id1 and the mission packs (every message the server delivered to its local client).
#
#   Scripts/wire-golden.sh          compare with Engine/Tests/QuakeHostTests/Fixtures/wire-golden.tsv
#   Scripts/wire-golden.sh --pin    write the fixture (only at the v2 branch point, or with the owner's approval)
#
# Needs the retail data (SWIFTQUAKE_DATA or "Game Files/id1") and the mission packs beside it.
set -euo pipefail
root=${0:A:h:h}
data=${SWIFTQUAKE_DATA:-$root/../Game Files/id1}
fixture="$root/Engine/Tests/QuakeHostTests/Fixtures/wire-golden.tsv"
levels="$root/Engine/Tests/QuakeHostTests/Fixtures/campaign-v1.tsv"

swift build --package-path "$root/Engine" --product quaketool --configuration release >/dev/null
tool="$(swift build --package-path "$root/Engine" --configuration release --show-bin-path)/quaketool"

table=$(mktemp)
trap 'rm -f "$table"' EXIT
{
    print "# SPDX-License-Identifier: GPL-2.0-or-later"
    print "# Wire golden pinned at the v2 branch point by Scripts/wire-golden.sh --pin. name, messages, bytes, SHA-256."
    for demo in demo1 demo2 demo3; do "$tool" wire --data "$data" --demo $demo; done
    "$tool" wire --data "$data" --encounter
    grep '^== ' "$levels" | while read -r _ game map; do
        if [[ $game == id1 ]]; then
            "$tool" wire --data "$data" --map "$map"
        else
            "$tool" wire --data "$data" --game "$game" --map "$map"
        fi
    done
} > "$table"

if [[ ${1:-} == --pin ]]; then
    cp "$table" "$fixture"
    print "Pinned $(grep -vc '^#' "$fixture") lines to ${fixture#$root/}."
elif diff -u "$fixture" "$table"; then
    print "Wire golden unchanged: $(grep -vc '^#' "$fixture") lines."
else
    print "The wire golden changed." >&2
    exit 1
fi
