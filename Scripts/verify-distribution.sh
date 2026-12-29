#!/bin/bash
# Verify one immutable, unpacked release. No build, signing, stapling or launch.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
fail() { printf 'Distribution check failed: %s\n' "$1" >&2; exit 1; }
[[ $# == 3 ]] || fail 'Usage: Scripts/verify-distribution.sh path/to/Reprise.app VERSION TEAM_ID'
app=$1
version=$2
team=$3
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Expected a three-part release version'
[[ $team =~ ^[A-Z0-9]{10}$ ]] || fail 'Expected a ten-character Apple Team ID'
[[ ${app##*/} == Reprise.app && $app != *[[:cntrl:]]* ]] || fail 'Expected a path ending in Reprise.app'
[[ $app == /* ]] || app="$(pwd -P)/$app"
path=$app
while [[ -n $path ]]; do
    [[ ! -L $path ]] || fail 'Symlink in bundle path'
    path=${path%/*}
done
cd -P -- "$app" || fail 'Bundle not found'
app=$PWD

# Only regular, single-link payloads. The stapled ticket may occupy Contents/CodeResources.
extra=$(find . -mindepth 1 ! \( \
    -type d \( -path ./Contents -o -path ./Contents/MacOS -o -path ./Contents/Resources -o -path ./Contents/Helpers \
        -o -path ./Contents/_CodeSignature \) -o \
    -type f -links 1 \( -path ./Contents/Info.plist -o -path ./Contents/MacOS/Reprise \
        -o -path ./Contents/Helpers/reprise-mcp \
        -o -path ./Contents/Resources/Reprise.icns -o -path ./Contents/_CodeSignature/CodeResources \
        -o -path ./Contents/CodeResources \) \) -print -quit) || fail 'Bundle enumeration failed'
[[ -z $extra ]] || fail 'Unexpected bundle entry or link'
for file in Info.plist MacOS/Reprise Helpers/reprise-mcp Resources/Reprise.icns _CodeSignature/CodeResources; do
    [[ -s Contents/$file && -r Contents/$file ]] || fail "Missing or unreadable Contents/$file"
done
binary=Contents/MacOS/Reprise
[[ -x $binary && -x Contents/Helpers/reprise-mcp ]] || fail 'Missing executable permission'
info=Contents/Info.plist
plutil -lint -s "$info" || fail 'Invalid Info.plist'
if plutil -type RepriseLocalBuild "$info" >/dev/null 2>&1; then
    fail 'Local prototype marker present'
fi
expect() {
    plutil -extract "$1" raw -expect "${3:-string}" -n "$info" | cmp -s - <(printf '%s' "$2") \
        || fail "Unexpected $1"
}
expect CFBundleIdentifier se.ninjasenap.Reprise
expect CFBundleShortVersionString "$version"
expect CFBundleExecutable Reprise
expect CFBundlePackageType APPL
expect CFBundleIconFile Reprise.icns
expect LSUIElement true bool

# Apple's TN3127 Developer ID Application requirement, pinned to the release team.
requirement='anchor apple generic and identifier "se.ninjasenap.Reprise"'
requirement+=' and certificate 1[field.1.2.840.113635.100.6.2.6]'
requirement+=' and certificate leaf[field.1.2.840.113635.100.6.1.13]'
requirement+=" and certificate leaf[subject.OU] = \"$team\""
codesign --verify --strict --deep --all-architectures "-R=$requirement" "$app" \
    || fail 'Invalid signature or unexpected Developer ID Application identity'

# Display defaults to the host slice, so check every architecture individually.
architectures=$(lipo -archs "$binary") || fail 'Cannot identify Mach-O architectures'
[[ $architectures =~ ^(arm64|x86_64)(\ (arm64|x86_64))?$ ]] || fail 'Unexpected architectures'
for arch in $architectures; do
    details=$(codesign --display --architecture "$arch" --verbose=4 "$app" 2>&1) || fail 'Cannot inspect signature'
    grep -Fxq 'VersionPlatform=1' <<< "$details" || fail "Expected macOS code in $arch"
    grep -Eq '^CodeDirectory .* flags=0x10000\(runtime\) ' <<< "$details" || fail "Expected hardened runtime in $arch"
    grep -Eq '^Timestamp=.+' <<< "$details" || fail "Missing secure timestamp in $arch"
    # No entitlement payload is approved for this target.
    for format in --xml --der; do
        bytes=$(codesign --display --architecture "$arch" --entitlements - "$format" "$app" | wc -c) \
            || fail "Cannot inspect entitlements in $arch"
        [[ $bytes -eq 0 ]] || fail "Unexpected entitlements in $arch"
    done
done

# Validation may need Apple network services. Missing tools or service errors block release.
xcrun stapler validate -q "$app" || fail 'Cannot validate a stapled notarization ticket'
assessment=$(spctl --assess --type execute --ignore-cache --no-cache --verbose=4 "$app" 2>&1) \
    || fail 'Gatekeeper rejected the bundle'
grep -Fxq 'source=Notarized Developer ID' <<< "$assessment" || fail 'Unexpected Gatekeeper assessment'
printf 'Verified Reprise %s for distribution.\n' "$version"
