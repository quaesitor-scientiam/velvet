# Description

`core` module is the engine of velvet. It contains all functionality related to
code analysis: parsing, the PSI (Program Structure Interface) tree, type inference,
symbol resolution, indexing, stub serialization, and shared utilities (logging,
bytes, utils, metadata, testing, tools).

This is a pure library layer. It has no dependency on LSP, JSON-RPC, or any editor
concept. The layers above (`workspace`, `lsp`, `cli`) all import from `core`; `core`
never imports from them.

## Sub-packages

| Package | Description |
|---|---|
| `psi` | Program Structure Interface — typed wrappers over the Tree-sitter AST |
| `psi/types` | V type system representation |
| `psi/search` | Cross-file reference and implementation searches |
| `index` | Persistent stub index — serialised to disk and loaded on startup |
| `parser` | Thin wrapper around the tree-sitter-v bindings |
| `lang` | Language-level helpers (zero-value synthesis, module utilities) |
| `loglib` | Structured logging |
| `bytes` | Binary serialization/deserialization primitives |
| `metadata` | Build metadata (version, commit, embedded stubs) |
| `testing` | Test helpers and benchmarking harness |
| `tools` | Developer utilities (project checker) |
| `utils` | Text offset computation and other small helpers |
