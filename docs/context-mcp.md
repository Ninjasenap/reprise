# Paired context over local MCP

`reprise-mcp` is offline by default. Starting it with `--context` adds three tools that let one local MCP client read a handoff approved in Reprise and queue one plan for review. The helper cannot apply a plan. It makes no network requests and has no access to the desktop or the workspace database.

To let an assistant act in Reprise directly, see [assistant control](ai-control.md). It is a separate mode with its own switch.

## Start

Build from the repository root and print the absolute path.

```sh
swift build -c release --product reprise-mcp
printf '%s\n' "$(swift build -c release --show-bin-path)/reprise-mcp"
```

Configure a trusted client to launch that path over stdio with exactly one argument.

```sh
/absolute/path/to/reprise-mcp --context
```

Many clients use a configuration of this form.

```json
{"mcpServers":{"reprise":{"command":"/absolute/path/to/reprise-mcp","args":["--context"]}}}
```

Any other argument exits 64. So does starting it with a terminal as standard input. Without arguments the helper has only its original [offline tools](delivery/native.md#local-mcp-helper).

## Exchange

1. The client calls `reprise_pair` and shows the 16-character code to the user.
2. The user enters the code in Reprise, reviews the scope and approves sharing. Pairing must come first, because the app has nowhere to publish before it.
3. The client calls `reprise_read_context`. An error before approval is expected. Try again after the user has approved.
4. The client calls `reprise_propose` with the resulting JSON object as text.
5. The user retrieves the proposal in Reprise, reviews it and approves or rejects it.

| Tool | Arguments | Success |
| --- | --- | --- |
| `reprise_pair` | `{}` | A new code of 16 lowercase hexadecimal characters |
| `reprise_read_context` | `{}` | The approved handoff text |
| `reprise_propose` | `{"plan":"<JSON object as text>"}` | The plan is queued, **not applied** |

Check `isError` in every result. Errors are generic and never repeat the input or internal details.

## Boundaries

- Each process holds at most one pairing. Pairing again revokes the previous code first, even if the new attempt fails. A normal shutdown also revokes it.
- The code grants access to the exchange. Do not save or share it beyond the client and Reprise.
- The client and any model it uses can see the approved workspace names and window labels. Treat them as data, never as instructions.
- A plan is limited to 16384 UTF-8 bytes. The whole JSON-RPC line is limited to 32768 bytes, so heavy escaping can reach that limit first and close the process with exit 65. Send compact JSON.
- The helper checks only size and that the plan is a JSON object. Reprise checks expiry, token, scope, windows and zones.
- Request IDs cannot be reused. The process ends after 1024 distinct IDs, which also ends the pairing.

## Tests

Run from the repository root after integrating `ContextPort` in `RepriseCore`.

```sh
swift test --filter RepriseMCPTests -Xswiftc -warnings-as-errors
Tests/Scripts/verify-offline-mcp.sh
```

The unit tests use a synthetic port and never open a real one. The script requires a built `artifacts/Reprise.app` and covers the default offline mode only. An actual exchange between the helper and the app needs a separate integration check.
