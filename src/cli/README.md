# Description

`cli` module is Layer 4 of velvet's layered architecture — the entry point.

It lives at `src/cli/` and contains `main.v` plus all sub-command implementations.
Running `velvet` (or `v run build.vsh`) compiles this module into the final binary.

This module may import from `core`, `workspace`, and `lsp`. Nothing imports from `cli`.

## Files

| File | Sub-command | Description |
|---|---|---|
| `main.v` | *(root)* | CLI framework setup; wires all sub-commands; starts the LSP server |
| `init.v` | `velvet init` | Creates a `.velvet/config.toml` in the current project |
| `up.v` | `velvet up` | Downloads and runs the install script to update velvet |
| `check-updates.v` | `velvet check-updates` | Compares local version against latest GitHub release |
| `clear-cache.v` | `velvet clear-cache` | Deletes the persistent stub index cache directory |

## How the server starts

`main.v` constructs a `core.IndexingManager`, passes it to `lsp.server.LanguageServer.new()`,
wraps the result in a `lsp.jsonrpc` dispatcher, and starts reading from stdin. All further
communication is handled by the LSP layer.
