# Description

`workspace` module is Layer 2 of velvet's layered architecture.

It lives at `src/workspace/` and bridges the gap between the pure analysis engine
(`core`) and the LSP adapter (`lsp`). It knows about real projects on disk — how to
find them, how to configure them, and how to invoke the V compiler against them.

This module may import from `core`. It must not import from `lsp` or `cli`.

## Sub-packages

| Package | Description |
|---|---|
| `config` | `EditorConfig` — loads and validates `config.toml`; defines all feature-flag types |
| `workspace` | `ProjectResolver` — root detection; `get_toolchain_candidates()` — V compiler discovery |
| `workspace/compiler` | Runs `v -check` and `v vet` as subprocesses and parses their diagnostic output |
| `workspace/flavors` | Platform-specific toolchain search strategies (PATH, symlinks, well-known install dirs) |

## Import paths

```v
import workspace.config
import workspace.workspace
import workspace.workspace.compiler
```

## Key types

- `config.EditorConfig` — the parsed contents of `config.toml`; also applied from LSP `initializationOptions`
- `workspace.ProjectResolver` — resolves the nearest `v.mod` or `.git` root for a given file URI
- `compiler.CompilerReportsSource` — runs the V compiler and returns `[]inspections.Report`
