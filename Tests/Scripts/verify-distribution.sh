#!/bin/bash
# Synthetic negative cases only. The stub executable must never be run or signed.
set -euo pipefail
unset CDPATH
cd -P "$(dirname "$0")/../.."
gate="$PWD/Scripts/verify-distribution.sh"
scratch=$(mktemp -d "${TMPDIR:-/private/tmp}/Reprise-gate.XXXXXXXX")
trap 'rm -r -- "$scratch"' EXIT
base=$(cd -P "$scratch" && pwd -P)
app="$base/release test/Reprise.app"
info="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/Reprise"
team=ABCDE12345
version=0.1.0
mkdir -p "$app/Contents/"{MacOS,Helpers,Resources,_CodeSignature}
cp Packaging/Info.plist "$info"
plutil -replace CFBundleShortVersionString -string "$version" "$info"
plutil -insert CFBundleIconFile -string Reprise.icns "$info"
printf 'fixture' > "$app/Contents/Resources/Reprise.icns"
printf 'fixture' > "$app/Contents/_CodeSignature/CodeResources"
printf 'fixture' > "$binary"
printf 'fixture' > "$app/Contents/Helpers/reprise-mcp"
chmod +x "$binary" "$app/Contents/Helpers/reprise-mcp"

checks=0
reject() {
    local reason=$1 output
    shift
    if output=$("$gate" "$@" 2>&1) || [[ $output != *"Distribution check failed: $reason"* ]]; then
        printf 'Expected refusal (%s), got: %s\n' "$reason" "$output" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
check() { reject "$1" "$app" "$version" "$team"; }

reject 'Usage'
reject 'Expected a three-part' "$app" 0.1 "$team"
reject 'Expected a ten-character' "$app" "$version" 'ABCDE12345"'
reject 'Expected a path' "$base/not-an-app" "$version" "$team"
reject 'Bundle not found' "$base/missing/Reprise.app" "$version" "$team"
ln -s "$app" "$base/Reprise.app"
reject 'Symlink in bundle path' "$base/Reprise.app" "$version" "$team"
ln -s "$base/release test" "$base/link"
reject 'Symlink in bundle path' "$base/link/Reprise.app" "$version" "$team"
ln -s nowhere "$app/Contents/CodeResources"
check 'Unexpected bundle entry'
unlink "$app/Contents/CodeResources"
touch "$app/.hidden"
check 'Unexpected bundle entry'
unlink "$app/.hidden"
ln "$binary" "$base/linked"
check 'Unexpected bundle entry'
unlink "$base/linked"
mv "$binary" "$base/saved"
check 'Missing or unreadable'
mv "$base/saved" "$binary"
chmod -x "$binary"
check 'Missing executable permission'
chmod +x "$binary"
reject 'Unexpected CFBundleShortVersionString' "$app" 1.0.0 "$team"
plutil -insert RepriseLocalBuild -bool false "$info"
check 'Local prototype marker'
plutil -remove RepriseLocalBuild "$info"
plutil -replace CFBundleIdentifier -string com.example.Other "$info"
check 'Unexpected CFBundleIdentifier'
plutil -replace CFBundleIdentifier -string se.ninjasenap.Reprise "$info"
plutil -replace LSUIElement -string true "$info"
check 'Unexpected LSUIElement'
plutil -replace LSUIElement -bool true "$info"
check 'Invalid signature'
printf 'ticket fixture' > "$app/Contents/CodeResources"
check 'Invalid signature'
printf 'Passed %s distribution refusal checks.\n' "$checks"
