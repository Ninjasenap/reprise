#!/bin/bash
set -euo pipefail
unset CDPATH
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd -P "$(dirname "$0")/.."

target=artifacts/Reprise.app
refuse() { echo "Refusing to overwrite an unrecognised bundle or follow a symlink." >&2; exit 1; }
check_paths() {
    local path links prior="$target/Contents/Info.plist"
    for path in artifacts "$target" Packaging Packaging/Info.plist Packaging/Reprise.icns; do
        [[ ! -L "$path" ]] || refuse
    done
    [[ -e "$target" ]] || return 0
    links="$(find "$target" -type l -print -quit)" || refuse
    [[ -d "$target" && -z "$links" ]] || refuse
    [[ "$(plutil -extract CFBundleIdentifier raw "$prior")" == se.ninjasenap.Reprise ]] || refuse
    [[ "$(plutil -extract RepriseLocalBuild raw "$prior")" == true ]] || refuse
    codesign --verify --strict "$target" || refuse
}

check_paths
swift build --configuration release --product Reprise -Xswiftc -warnings-as-errors
binary="$(swift build --configuration release --show-bin-path)/Reprise"
swift build --configuration release --product reprise-mcp -Xswiftc -warnings-as-errors
helper="$(swift build --configuration release --show-bin-path)/reprise-mcp"
for path in "$binary" "$helper"; do
    [[ ! -L "$path" && -f "$path" && -x "$path" ]] || refuse
done
check_paths
mkdir -p artifacts
stage="$(mktemp -d artifacts/.reprise.XXXXXXXX)"
trap 'if [[ ! -d "$stage/prior.app" ]]; then rm -rf "$stage"; fi' EXIT
bundle="$stage/Reprise.app"
info="$bundle/Contents/Info.plist"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Helpers"
cp Packaging/Info.plist "$info"
plutil -insert RepriseLocalBuild -bool true "$info"
cp "$binary" "$bundle/Contents/MacOS/Reprise"
cp "$helper" "$bundle/Contents/Helpers/reprise-mcp"
mkdir -p "$bundle/Contents/Resources"
cp Packaging/Reprise.icns "$bundle/Contents/Resources/"
plutil -insert CFBundleIconFile -string Reprise.icns "$info"
plutil -lint "$info"
strip -S "$bundle/Contents/MacOS/Reprise" "$bundle/Contents/Helpers/reprise-mcp"
# Nested code first. The outer signature seals it.
codesign --force --sign - --options runtime --timestamp=none \
    --identifier se.ninjasenap.Reprise.mcp "$bundle/Contents/Helpers/reprise-mcp"
codesign --force --sign - --options runtime --timestamp=none "$bundle"
codesign --verify --strict "$bundle"

# Preserve the previous build if publishing the verified bundle fails.
check_paths
if [[ -d "$target" ]]; then mv "$target" "$stage/prior.app"; fi
if ! mv "$bundle" "$target"; then
    if [[ -d "$stage/prior.app" ]]; then mv "$stage/prior.app" "$target"; fi
    exit 1
fi
rm -rf "$stage/prior.app"
echo "$PWD/$target"
