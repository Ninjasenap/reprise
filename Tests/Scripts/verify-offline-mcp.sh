#!/bin/bash
# Compare the standalone offline subprocess to the app's read-only preview.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
cd -P "$(dirname "$0")/../.."
fail() { printf 'Offline adapter check failed: %s\n' "$1" >&2; exit 1; }

swift build -c release --product reprise-mcp -Xswiftc -warnings-as-errors
server="$(swift build -c release --show-bin-path)/reprise-mcp"
app=artifacts/Reprise.app/Contents/MacOS/Reprise
[[ -x $server && -x $app ]] || fail 'Missing executable'
imports=$(otool -L "$server") || fail 'Cannot read linked libraries'
case "$imports" in
    *AppKit.framework*|*SwiftUI.framework*|*ApplicationServices.framework*|*libsqlite*)
        fail 'Offline target links a desktop or storage framework' ;;
esac
request='{"version":1,"project":"ABCDEF01-2345-4678-9ABC-DEF012345678","revision":7,"command":"Spara layout här 26/37/37 i två rader","width":5120,"height":1415}'
preview=$("$app" --preview-layout <<< "$request") || fail 'Cannot obtain reference preview'
messages() {
    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}'
    printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    printf '%s\n' '{"jsonrpc":"2.0","id":"list","method":"tools/list"}'
    printf '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"reprise_preview_layout","arguments":%s}}\n' "$request"
    printf '%s\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"apply","arguments":{"value":"fixture-must-stay-private"}}}'
}
output=$(messages | "$server") || fail 'Read-only adapter exited unexpectedly'
[[ $(wc -l <<< "$output") -eq 4 ]] || fail 'Wrong response count'
[[ $output != *fixture-must-stay-private* ]] || fail 'Returned rejected arguments'
read_field() { sed -n "${1}p" <<< "$output" | plutil -extract "$2" raw -o - -; }
[[ $(read_field 1 result.protocolVersion) == 2025-11-25 ]] || fail 'Protocol mismatch'
[[ $(read_field 2 id) == list ]] || fail 'Request identifier changed'
[[ $(read_field 3 result.content.0.text) == "$preview" ]] || fail 'CLI and MCP preview differ'
[[ $(read_field 4 error.code) == -32602 ]] || fail 'Unadvertised operation accepted'
if "$server" unexpected </dev/null >/dev/null; then
    fail 'Unexpected arguments accepted'
else
    [[ $? == 64 ]] || fail 'Unexpected arguments did not produce a usage error'
fi
echo 'PASS · Local stdio lifecycle, preview equivalence and unsupported action refusal.'
