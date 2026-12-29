#!/bin/bash
# Non-interactive source checks. Query the schema without opening the UI, granting access or publishing.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
cd -P "$(dirname "$0")/.."
fail() { printf 'Source check failed: %s\n' "$1" >&2; exit 1; }

[[ -f LICENSE ]] && grep -Fxq 'MIT License' LICENSE || fail 'Missing MIT licence'
for script in Scripts/*.sh Tests/Scripts/*.sh; do bash -n "$script"; done
if [[ -d .git || -f .git ]]; then
    git diff --check
    git diff --cached --check
    git check-ignore -q resources/example || fail 'Reference tree must remain ignored'
    unexpected=$(git ls-files -- resources .build .local artifacts '*.p12' '*.p8' '*.key' '*.pem' '*.mobileprovision' '*.app/*')
    [[ -z $unexpected ]] || fail 'Local, reference or signing data is tracked'
fi

# This project currently has no external Swift packages or binary targets.
# Review any change to that trust boundary before updating the policy.
deps=$(swift package show-dependencies --format json)
direct=$(printf '%s' "$deps" | plutil -extract dependencies json -o - - | tr -d '[:space:]') \
    || fail 'Cannot read the Swift dependency list'
[[ $direct == '[]' ]] || fail 'Unexpected third-party Swift dependencies'
# Without the helper, the paired process tests are skipped.
swift build --product reprise-mcp -Xswiftc -warnings-as-errors
helper="$(swift build --show-bin-path)/reprise-mcp"
[[ -x $helper ]] || fail 'Missing MCP helper for the paired tests'
REPRISE_CONTEXT_TEST_BINARY="$helper" swift test -Xswiftc -warnings-as-errors
Tests/Scripts/verify-distribution.sh
Scripts/build-app.sh
app=artifacts/Reprise.app
binary="$app/Contents/MacOS/Reprise"
codesign --verify --strict --deep --all-architectures "$app"
details=$(codesign --display --verbose=4 "$app" 2>&1)
grep -Eq '^CodeDirectory .*flags=0x10002\(adhoc,runtime\)' <<< "$details" || fail 'Expected hardened local code'
for format in --xml --der; do
    bytes=$(codesign --display --entitlements - "$format" "$app" | wc -c) || fail 'Cannot inspect entitlements'
    [[ $bytes -eq 0 ]] || fail 'Unexpected entitlements'
done
count=$(find "$app" -type f | wc -l) || fail 'Cannot enumerate files'
[[ $count -eq 5 && -x $app/Contents/Helpers/reprise-mcp ]] || fail 'Unexpected local payload'
links=$(find "$app" -type l -print -quit) || fail 'Cannot check for links'
[[ -z $links ]] || fail 'Unexpected bundle link'
imports=$(otool -L "$binary" | awk 'NR > 1 {print $1}') || fail 'Cannot inspect linked libraries'
[[ -n $imports ]] || fail 'No linked libraries found'
while IFS= read -r library; do
    [[ $library == /System/Library/Frameworks/* || $library == /usr/lib/* ]] || fail 'Unexpected linked library'
done <<< "$imports"
# Scan the linked executable itself so a build flag regression cannot silently ship fixtures.
if grep -aE -- '--check-(windows|switch|fast-switch|access|shortcuts|dial|drag)|--fixture-(window|drag)|Reprise-Edge-|/Users/[^/]+/|reprise-probe' "$binary" >/dev/null; then
    fail 'Found test mode, probe or local user path in the app'
else
    [[ $? == 1 ]] || fail 'Payload check failed'
fi
schema=$("$binary" --configuration-schema) || fail 'Cannot discover the settings schema'
[[ $(plutil -extract version raw -o - - <<< "$schema") == 1 ]] || fail 'Unexpected settings schema'
[[ $(plutil -extract approvalRequired raw -o - - <<< "$schema") == true ]] || fail 'Missing approval rule'
[[ $(plutil -extract layoutPreview.flag raw -o - - <<< "$schema") == --preview-layout ]] || fail 'Missing layout preview'
request='{"version":1,"project":"ABCDEF01-2345-4678-9ABC-DEF012345678","revision":7,"command":"Spara layout 26/37/37 som Studio","width":5120,"height":1415}'
preview=$("$binary" --preview-layout <<< "$request") || fail 'Offline layout preview failed'
[[ $(plutil -extract status raw -o - - <<< "$preview") == preview ]] || fail 'Invalid preview result'
[[ $(plutil -extract approvalRequired raw -o - - <<< "$preview") == true ]] || fail 'Approval rule lost'
[[ $(plutil -extract proposal.changes.0.widths raw -o - - <<< "$preview") == 26/37/37 ]] || fail 'Incorrect ratio'
[[ $(plutil -extract zones.1.width raw -o - - <<< "$preview") == 1895 ]] || fail 'Wrong middle width'
if rejected=$("$binary" --preview-layout <<< '{"unexpected":"do not echo"}'); then
    fail 'Layout preview accepted invalid input'
else
    [[ $? == 65 && $rejected == '{"version":1,"status":"invalid"}' ]] || fail 'Unexpected error output'
fi
if "$binary" unexpected --preview-layout </dev/null >/dev/null; then
    fail 'Layout preview accepted unexpected arguments'
else
    [[ $? == 64 ]] || fail 'Wrong exit code for layout arguments'
fi
if "$binary" --configuration-schema unexpected >/dev/null; then
    fail 'Settings discovery accepted unexpected arguments'
else
    [[ $? == 64 ]] || fail 'Settings discovery returned an unexpected error'
fi
Tests/Scripts/verify-offline-mcp.sh
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
if result=$(Scripts/verify-distribution.sh "$app" "$version" ABCDE12345 2>&1); then
    fail 'Local build accepted by distribution check'
fi
[[ $result == *'Local prototype marker present'* ]] || fail 'Local build declined for the wrong reason'
echo "PASS · Synthetic tests and local package checks. No distribution approval."
