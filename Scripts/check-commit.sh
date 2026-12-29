#!/bin/bash
# Checks one exact commit in a clean clone, without local or uncommitted files, and keeps the log in .local.
# Usage: Scripts/check-commit.sh [commit]. This decides whether a commit may be merged.
set -euo pipefail
unset CDPATH
cd -P "$(dirname "$0")/.."
# The standalone Command Line Tools cannot build the SwiftUI macros.
if [[ -z ${DEVELOPER_DIR:-} && $(xcode-select -p 2>/dev/null) == */CommandLineTools ]]; then
    for xcode in /Applications/Xcode.app /Applications/Xcode-beta.app; do
        [[ -d $xcode/Contents/Developer ]] && export DEVELOPER_DIR="$xcode/Contents/Developer" && break
    done
fi
commit=$(git rev-parse --verify "${1:-HEAD}^{commit}")
common=$(cd -P "$(git rev-parse --git-common-dir)" && pwd)
logs="$(dirname "$common")/.local/checks"
mkdir -p "$logs"
log="$logs/$commit.log"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git clone --quiet --no-checkout "$common" "$work/reprise"
git -C "$work/reprise" checkout --quiet --detach "$commit"

status=0
{
    printf 'Commit %s\nStarted %s\n' "$commit" "$(date '+%Y-%m-%d %H:%M:%S %z')"
    swift --version 2>&1
    (cd "$work/reprise" && Scripts/check-source.sh) 2>&1
} > "$log" || status=$?
[[ -z $(git -C "$work/reprise" status --porcelain) ]] || { echo 'The checks changed tracked files' >> "$log"; status=1; }
if [[ $status -eq 0 ]]; then result=PASS; else result=FAIL; fi
printf '%s %s exit %s, %s\n' "$result" "$commit" "$status" "$(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$log"
printf 'Log: %s\n' "$log"
exit "$status"
