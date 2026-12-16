#!/bin/bash
#
# Prints `true` when the commits of a push or pull request need CI, and `false` when they don't.
#
#   needs-ci.sh <base> <head> <default-branch>
#
# CI is not needed when every commit from <base> to <head> is a `docs:` or `style:` one, with or without a scope, or has
# `[skip-ci]` at the start or the end of its subject. Merge commits are not taken into account.

set -euo pipefail

base="$1"
head="$2"

# A new branch or tag has no base (it is all zeros), and a force push can leave one that no longer exists.
if ! git cat-file -e "$base^{commit}" 2> /dev/null; then
    base="origin/$3"
fi

subjects="$(git log --no-merges --format=%s "$base..$head")"

# Without commits to judge, as for a tag on the default branch, CI runs.
if [[ -z "$subjects" ]] \
    || grep -qvE '^(docs|style)(\([^)]*\))?:|^\[skip[- ]ci\]|\[skip[- ]ci\]$' <<< "$subjects"; then
    echo true
else
    echo false
fi
