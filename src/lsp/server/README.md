# Description

`server` module implements the Language Server Protocol server for velvet.

It lives at `src/lsp/server/` and is imported as `lsp.server`.

This module translates between LSP wire messages and the core engine. It contains
no language-intelligence logic of its own — all symbol resolution, type inference,
and indexing are delegated to `core`.

## Sub-packages

| Package | Description |
|---|---|
| `code_lens` | Code lens visitor (run, test, interface/struct lenses) |
| `completion` | Completion context, result set, and 19 completion providers |
| `documentation` | Hover documentation builder for all PSI element kinds |
| `file_diff` | Lightweight workspace-edit diff builder |
| `folding` | Folding range visitor |
| `hints` | Inlay hints visitor |
| `inspections` | Diagnostic report types and PSI-based inspection passes |
| `intentions` | Code actions and compiler quick-fixes |
| `progress` | LSP work-done progress tracker |
| `protocol` | LSP client wrapper (notifications, requests to the editor) |
| `semantic` | Semantic token visitors (dumb-aware and resolve-based) |
| `tform` | Conversion helpers between PSI ranges and LSP ranges |

## Import paths

All sub-packages are imported with the full path, e.g.:

```v
import lsp.server.tform
import lsp.server.completion
import lsp.server.intentions
```

## Intentions (code actions)

Each intention lives in `src/lsp/server/intentions/` and implements the
`Intention` interface (id, name, is_available, invoke).  Intentions are
registered in `general.v` → `initialize()`.

| File | ID | Name | Trigger |
|---|---|---|---|
| `ExtractVariableIntention.v` | `velvet.extractVariable` | Extract variable | Cursor on any compound expression |
| `ExtractFunctionIntention.v` | `velvet.extractFunction` | Extract function | Cursor on a statement inside a function body |
| `GenerateConstructorIntention.v` | `velvet.generateConstructor` | Generate constructor | Cursor on a struct name or anywhere inside the struct body |
| `ConvertIfToMatchIntention.v` | `velvet.convertIfToMatch` | Convert if/else to match | Cursor on the leading `if` of an `==`-chain |
| `ImplementInterfaceIntention.v` | `velvet.implementInterface` | Implement interface | Cursor on a struct name |
| `MakePublicIntention.v` | `velvet.makePublic` | Make public | Cursor on a private declaration |
| `AddHeapAttributeIntention.v` | `velvet.addHeapAttribute` | Add `[heap]` | Cursor on a struct name |
| `AddFlagAttributeIntention.v` | `velvet.addFlagAttribute` | Add `[flag]` | Cursor on an enum name |
