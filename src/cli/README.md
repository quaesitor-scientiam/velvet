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
| `doctor.v` | `velvet doctor` | Prints a structured environment report for bug reports |

## Sub-command: `velvet doctor`

`velvet doctor` prints a structured snapshot of the local environment in a
format designed to be pasted directly into a bug report.  It covers:

- **V toolchain** — absolute path to the `v` executable found on PATH and its
  version string (obtained by running `v version`).
- **Configuration** — the path and full contents of the global config
  (`~/.config/velvet/config.toml`) and the local config
  (`.velvet/config.toml` in the current working directory), if they exist.
- **Cache** — the path to the cache directory and its total size on disk.
- **Stub index** — whether the stubs directory exists and, if so, the packed
  version number stored in `version.txt`.
- **Log file** — path to the current log file and its size.
- **velvet binary** — version, commit hash, and absolute path of the binary
  being executed.

### Usage

```sh
velvet doctor
```

No flags.  The command is read-only; it never modifies any files.

## How the server starts

`main.v` constructs a `core.IndexingManager`, passes it to `lsp.server.LanguageServer.new()`,
wraps the result in a `lsp.jsonrpc` dispatcher, and starts reading from stdin. All further
communication is handled by the LSP layer.
