#!/bin/bash
# Checks one exact commit in a clean clone, without local or uncommitted files, and keeps the log in .local.
# Usage: Scripts/check-commit.sh [commit]. This decides whether a commit may be merged.
# A run normally takes about two minutes. After 15 it is stopped and fails, since a test that fills Swift's thread
# pool also stops the time limits inside the test process. REPRISE_CHECK_LIMIT sets another limit in seconds.
set -euo pipefail
limit=${REPRISE_CHECK_LIMIT:-900}
[[ $limit =~ ^[1-9][0-9]{0,5}$ ]] || { echo 'REPRISE_CHECK_LIMIT must be whole seconds' >&2; exit 2; }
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
group=
# One process and everything that descends from it.
family() {
    ps -axo pid=,ppid= | awk -v root="$1" '{ parent[$1] = $2 }
        END { for (pid in parent) { p = pid; while (p != root && p in parent && p > 1) p = parent[p]; if (p == root) print pid } }'
}
# The checks run in a process group of their own. SwiftPM gives the test process another one, so the processes that
# descend from the checks are listed first. Everything they started is ended and nothing else.
stop_group() {
    [[ -n $group ]] || return 0
    local pid alive groups='' own
    own=$(ps -o pgid= -p $$ | tr -d ' ')
    for pid in $(family "$group"); do
        pid=$(ps -o pgid= -p "$pid" | tr -d ' ') || continue
        [[ -z $pid || $pid == "$own" || " $groups " == *" $pid "* ]] || groups="$groups $pid"
    done
    [[ " $groups " == *" $group "* ]] || groups="$groups $group"
    for pid in $groups; do kill -TERM -- "-$pid" 2>/dev/null || true; done
    for _ in 1 2 3 4 5; do
        alive=
        for pid in $groups; do ! kill -0 -- "-$pid" 2>/dev/null || alive=1; done
        [[ -n $alive ]] || break
        sleep 1
    done
    for pid in $groups; do kill -KILL -- "-$pid" 2>/dev/null || true; done
    group=
}
trap 'stop_group; rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
git clone --quiet --no-checkout "$common" "$work/reprise"
git -C "$work/reprise" checkout --quiet --detach "$commit"

checks() {
    printf 'Commit %s\nStarted %s\n' "$commit" "$(date '+%Y-%m-%d %H:%M:%S %z')"
    swift --version
    cd "$work/reprise"
    Scripts/check-source.sh
}
status=0
set -m
checks > "$log" 2>&1 < /dev/null &
group=$!
set +m
end=$((SECONDS + limit))
while kill -0 "$group" 2>/dev/null && [[ $SECONDS -lt $end ]]; do sleep 1; done
if kill -0 "$group" 2>/dev/null; then
    leader=$group
    stop_group
    wait "$leader" 2>/dev/null || true
    printf '\nStopped after %s seconds. A test or command hung. The last lines above show how far it came.\n' "$limit" >> "$log"
    status=124
else
    wait "$group" || status=$?
    stop_group
fi
[[ -z $(git -C "$work/reprise" status --porcelain) ]] || { echo 'The checks changed tracked files' >> "$log"; status=1; }
if [[ $status -eq 0 ]]; then result=PASS; else result=FAIL; fi
printf '%s %s exit %s, %s\n' "$result" "$commit" "$status" "$(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$log"
printf 'Log: %s\n' "$log"
exit "$status"
