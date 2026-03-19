# Description

`lsp` module is Layer 3 of velvet's layered architecture.

It lives at `src/lsp/` and contains the JSON-RPC transport, the LSP type definitions,
and the language server implementation.

This module may import from `core` and `workspace`. It must not import from `cli`.

## Sub-packages

| Package | Description |
|---|---|
| `jsonrpc` | JSON-RPC 2.0 transport: framing, dispatch, request/response/notification types |
| `streams` | I/O stream wrappers used by the JSON-RPC layer |
| `log` | LSP-aware log sink (forwards to `window/logMessage`) |
| `server` | Full LSP server implementation — see `server/README.md` for details |

## Import paths

```v
import lsp
import lsp.jsonrpc
import lsp.server
import lsp.server.tform
```

## LSP type definitions

The `*.v` files at the root of `src/lsp/` (e.g. `lsp.v`, `types.v`) define all LSP
protocol types used across the codebase. These are imported simply as `import lsp`.

## Key rule

The `lsp` layer is stateless with respect to language intelligence. Every feature
handler (hover, completion, go-to-definition, etc.) delegates immediately to `core`
for the actual analysis. The server layer only owns the file-open/close bookkeeping
(`opened_files map[lsp.DocumentUri]core.OpenedFile`) and the indexing manager
(`core.IndexingManager`).
