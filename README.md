# velvet

**V Enhanced Language and Tooling** — an editor-agnostic language platform for the V programming language, exposing a full Language Server Protocol implementation. A maintained hard fork of [vlang/v-analyzer](https://github.com/vlang/v-analyzer) with significant bug fixes, feature additions, and architectural improvements. Zed, Neovim, and CLion are all first-class clients.

---

## Architecture

Velvet is designed in layers. Intelligence flows downward; editor integration flows upward. No layer may import from a layer above it.

```txt
Layer 1 — Core Engine       src/core/
  PSI, type inference, symbol resolution, indexing, diagnostics logic.
  Pure library. No LSP, no editors, no JSON-RPC.

Layer 2 — Workspace         src/workspace/
  Project root resolution, toolchain detection, build flags,
  compiler process management, caching strategies.
  This is where CLion compatibility and multi-root support lives.

Layer 3 — LSP Adapter       src/lsp/
  Translates LSP ↔ core engine. Stateless. No business logic.
  If it's not in the LSP spec, it doesn't belong here.

Layer 4 — CLI               src/cli/
  Entry point and sub-commands (up, init, check-updates, clear-cache).

Layer 5 — Editor Extensions (separate repositories)
  zed-v / v-enhanced  — launches LSP, registers language, Zed UI affordances.
  Neovim              — standard LSP client configuration.
  CLion               — via LSP4IJ plugin.
```

**Key rule:** All intelligence flows downward. Editors → LSP → Workspace → Core. Core never imports LSP or editor packages.

---

## Table of Contents

- [Architecture](#architecture)
- [Features](#features)
- [Building from Source](#building-from-source)
- [Installation](#installation)
- [Staying Up to Date](#staying-up-to-date)
- [Configuration](#configuration)
- [Editor Support](#editor-support)
  - [Zed](#zed)
  - [Neovim](#neovim)
    - [Code Lens in Neovim](#code-lens-in-neovim)
  - [CLion](#clion)
    - [Prerequisites](#prerequisites)
    - [Adding velvet via LSP4IJ](#adding-velvet-via-lsp4ij)
    - [Code Lens in CLion](#code-lens-in-clion)
- [Troubleshooting](#troubleshooting)
  - [Default keymaps produce nothing (grt, grr, grn, gO)](#default-keymaps-produce-nothing-grt-grr-grn-go)
- [Relationship to Upstream](#relationship-to-upstream)
- [Authors](#authors)
- [License](#license)

---

## Features

### Code Completion / IntelliSense

19 context-aware providers covering struct fields, methods, module members, keywords, attributes, compile-time constants, import paths, and more.

**Generic-aware completions** — completion after `.` on a generic instantiation resolves field and method types correctly. For example:

```v
struct Container[T] {
    value T
}

c := Container[Point]{ value: Point{} }
c.  // 'value' now shows type Point, not T
```

This works for generic stdlib types too — `[]int`, `map[string]int`, and user-defined generics all resolve their type parameters through the instantiation.

**Struct literal field completions with default values** — when completing inside a struct literal, fields with declared default values prefill the default rather than the zero value:

```v
struct Config {
    timeout int = 5000
    retries int = 3
}

// Typing `Config{ ` and triggering completion suggests:
//   timeout: 5000
//   retries: 3
// instead of:
//   timeout: 0
//   retries: 0
```

### Go-to-Definition, Type Definition, Implementation

Navigate to any symbol's declaration, the type of a variable, or all concrete implementations of an interface.

**`$if` compile-time conditions** — pressing go-to-definition on the condition identifier inside a `$if` block navigates to the constant's definition in the stubs index:

```v
$if windows {    // go-to-def on 'windows' → jumps to its ConstantDefinition
    ...
}
```

`@FILE`, `@LINE`, `@MOD`, and the other compile-time built-in identifiers are compiler intrinsics with no source location — go-to-definition returns no links rather than crashing.

### Find All References

PSI-based cross-file search; not text search, uses the program structure index.

### Symbol Rename

Safe cross-file rename across all occurrences in the workspace; uses the live parse tree for the open file and batch-parses all other affected files to guarantee correct positions everywhere.

### Hover Documentation

Rich markdown for every symbol kind: functions, methods, structs, interfaces, enums, type aliases, constants, variables, parameters, enum fields, import paths, and generic parameters. Attributes such as `[deprecated]`, `[heap]`, and `[flag]` are shown above the declaration.

`@FILE`, `@LINE`, `@MOD`, and all other compile-time built-in identifiers show a description on hover instead of nothing.

**Struct hover** renders the full struct body, not just the name. Fields are grouped by access modifier and displayed with their types:

```v
struct Rectangle {
    pub:
        origin Point
    pub mut:
        width  f64
        height f64
}
```

**Interface hover** renders the full interface body with methods and fields:

```v
interface Animal {
    name string
    sound() string
    move()
}
```

**Enum hover** renders all fields with their computed numeric values. Implicit auto-increment values, explicit values, and `[flag]` bitfield binary representations are all shown:

Module: **main**

```v
enum Direction {
    north = 0
    south = 1
    east = 2
    west = 3
}
```

For `[flag]` enums, each field shows its binary representation alongside its decimal value:

```v
enum Permission {
    read    = 0b001 (1)
    write   = 0b010 (2)
    execute = 0b100 (4)
}
```

### Inlay Hints

Type hints after `:=`, parameter name hints at call sites, range operator hints, implicit `err →` hints in `or {}` blocks, enum field value hints, constant type hints, and inferred return type hints on anonymous functions.

**Anonymous function return type hints** — anonymous functions with no explicit return type show the inferred return type as an inlay hint on the closing `}`:

```v
f := fn(x int) { return x * 2 }  // shows: }  → int

arr.map(fn(it int) {              // shows: }  → bool
    return it > 0
})
```

The hint is suppressed when an explicit return type is already written. Configurable via `enable_anon_fn_return_type_hints` (see [Configuration](#configuration)).

### Semantic Syntax Highlighting

Two-pass system: resolve-based for accurate colouring on smaller files, syntax-based fast pass for large files. Distinguishes user-defined vs built-in functions, and read vs write variable access.

### Formatting

Via `v fmt`; always idiomatic, handles generics, attributes, and C interop.

### Signature Help

Active parameter highlighted as you type; retriggered on `,` and ` `.

**Struct literal signature help** — typing `StructName{` or placing the cursor inside a struct literal triggers a persistent "remaining fields" popup showing every field that has not yet been assigned, with its type. As you fill in fields, they disappear from the hint. The field under the cursor is highlighted as the active parameter, matching the UX of Rust-analyzer's struct completions. Triggered by `{` in addition to the existing `(` and `,` triggers.

### Folding Ranges

Function bodies, struct/interface/enum bodies, `if`/`else`, `for`, `match`, all `{}` blocks.

### Selection Range

Structural selection expansion (Alt+Shift+→ in Zed); each press expands the selection one syntactic level outward: identifier → expression → statement → block → function body → file.

### Document Symbols

Full nested outline: functions, structs with fields, interfaces with methods, enums with values, constants, type aliases.

### Workspace Symbols

Global search backed by the persistent stub index; fast, not a live file scan.

### Document Highlights

Read vs write access highlighted differently; updates on cursor move.

### Code Actions

Make Mutable, Make Public, Add `[heap]`, Add `[flag]`, Import Module, Remove Unused Import.

**Extract Variable** — replaces any selected expression with a fresh `name := expr` declaration inserted on the line above. Trigger: place the cursor on a compound expression and invoke the code-action light-bulb. The variable name is inferred from the expression where possible (e.g. `foo.bar()` → `bar`), otherwise `extracted` is used. If the suggested name already exists as an identifier in the file, velvet automatically appends an incrementing number to avoid shadowing: `extracted`, `extracted2`, `extracted3`, and so on (the same applies to any inferred name such as `bar`, `bar2`, `bar3`, …).

**Extract Function** — wraps the selected statement(s) into a new `fn` inserted immediately after the enclosing function. Velvet analyses the selection to infer parameters (outer-scope variables that the selection reads) and return values (variables defined inside the selection and used after it). A single return value is returned directly; multiple values are returned as a tuple and unpacked at the call site. Types are resolved from the PSI type-inference engine; when a type cannot be determined a `/* T */` placeholder comment is emitted so the code still compiles after manual fixup. Trigger: place the cursor on a statement, or make a multi-line selection spanning several statements, then invoke the code-action light-bulb.

**Generate constructor** — when the cursor is on a struct declaration, generates a `new_<struct_name>(field1 Type1, field2 Type2, ...) StructName` factory function and inserts it directly after the struct's closing brace. Fields that already declare a default value in the struct definition are omitted from the parameter list — only required (non-defaulted) fields become parameters. The visibility of the constructor matches the struct (a `pub` struct gets a `pub fn`). The constructor name follows V naming convention: PascalCase struct names are converted to snake_case (e.g. `MyHttpServer` → `new_my_http_server`). If a constructor with that name already exists in the file the action is suppressed. Trigger: place the cursor on the struct name and invoke the light-bulb.

**Convert `if`/`else` to `match`** — converts an `if` / `else if` chain whose every branch compares the same subject expression with `==` into an idiomatic V `match` block. A trailing `else` branch is preserved as the `match else` arm. Trigger: place the cursor anywhere on the leading `if` keyword and invoke the light-bulb.

**Implement interface** — when the cursor is on a struct declaration, scans all interfaces defined in the workspace and generates stub method bodies for every method the struct does not yet implement. Methods that the struct already satisfies (through `search.supers`) are skipped. If two unimplemented interfaces share a method name, only one stub is emitted. Each stub contains `// TODO: implement` and follows V naming conventions (single-letter receiver). Trigger: place the cursor on the struct name and invoke the light-bulb.

**Inline Variable** — the inverse of Extract Variable. Place the cursor on any `x := <expr>` declaration and invoke the light-bulb; velvet replaces every reference to `x` in the enclosing block with the original RHS expression and removes the declaration line. Only available when the variable is referenced at least once (a zero-reference variable is dead and covered by the unused-variable warning instead). If the RHS has side effects and is referenced more than once, the expression will be evaluated multiple times — this is the standard trade-off for inline-variable refactoring.

**Add missing match arms** — when the cursor is anywhere inside (or immediately before) a `match` expression whose subject is an enum type, detects which enum variants are not yet covered and inserts stub arms with `// TODO: implement` bodies for each missing one. Suppressed when an `else` arm is already present. Triggered automatically by the V compiler's `match must be exhaustive` diagnostic. Example: a `match d { .north { ... } }` on a four-variant `Direction` enum will offer to insert `.south`, `.east`, and `.west` arms in one action.

### Code Lens

*Currently not supported by Zed*. Inline annotations above `fn main()`, test functions, interface declarations, and struct declarations; shows run controls and implementation counts (see [Editor Support](#editor-support) for per-editor setup).

### Diagnostics

Real V compiler errors, warnings, and notices; unused symbols tagged with `DiagnosticTag.unnecessary`, deprecated symbols with `DiagnosticTag.deprecated`.

**Crash protection** — velvet wraps every `v -check`, `v vet`, and `v fmt` invocation in a hard timeout (30 s for compiler passes, 15 s for formatting). If a V compiler process hangs or crashes and leaves an orphaned `v.exe` behind, velvet kills the orphan, discards the result, and continues serving other requests without freezing the editor. The background diagnostic thread is also monitored by a watchdog goroutine; if a task runs longer than 60 seconds the worker is automatically restarted so the language server stays responsive even after a V compiler crash.

**Incremental text sync** — velvet advertises `TextDocumentSyncKind.incremental` and applies
per-keystroke diffs rather than receiving the entire file on every change. This significantly
reduces memory churn and CPU load when editing large files.

**PSI-based warnings** (velvet-native):

- **Unused parameter** — warns when a function or method parameter is declared but never referenced in the body. Parameters prefixed with `_` and parameters in `test_*` functions are silently ignored. Disabled by default; enable via `enable_unused_parameter_warning = true` in `[inspections]`.

- **Unused variable** — warns in real time when a local variable declared with `:=` is never referenced after its declaration. Variables prefixed with `_` and variables in `test_*` functions are excluded. Enabled by default; disable via `enable_unused_variable_warning = false` in `[inspections]`. Because this is PSI-based, it appears instantly as you type — no compiler round-trip needed.

- **Unused import** — warns in real time when a module is imported but no unqualified reference to `module.symbol` appears anywhere in the file. Selective imports (`import os { getenv }`) are excluded from tracking because they expose individual symbols rather than a module qualifier. Enabled by default; disable via `enable_unused_import_warning = false` in `[inspections]`.

- **Dead / unreachable code** — flags statements that follow an unconditional transfer of control (`return`, `break`, `continue`, `goto`, or a call to `panic()`/`exit()`) in the same block. Unreachable statements are rendered with `DiagnosticTag.unnecessary` (greyed-out in most editors). Always enabled; no config flag. This is something V's compiler does not warn about, making velvet visibly smarter than a raw compiler pass.

- **Interface compliance check** — warns at edit time when a struct has started implementing an interface (it already provides at least one required method) but is still missing others. The warning appears on the struct name and lists every missing method by name, for example: `struct 'Dog' partially implements 'Animal' but is missing: move`. Always enabled; no config flag needed. Structs with no methods at all are never flagged, preventing false positives from coincidental name matches.

---

## Building from Source

**This repository uses nested Git submodules.** Clone with:

```sh
git clone --recurse-submodules https://github.com/DaZhi-the-Revelator/velvet
```

**If** you already cloned the repository with:

```sh
git clone https://github.com/DaZhi-the-Revelator/velvet
```

without `--recurse-submodules`, run this command in the created `velvet` subdirectory:

```sh
git submodule update --init --recursive
```

This initializes both `tree_sitter_v` (the V grammar) and the nested `tree_sitter_v/bindings/core` submodule (the tree-sitter C runtime). **Omitting `--recursive` is the most common cause of build failures** (`tree_sitter/api.h` not found).

**On NixOS or inside a Nix derivation**, the build system automatically detects the Nix environment (via `/etc/NIXOS` or the `NIX_BUILD_TOP` environment variable) and disables the `-static` linker flag, which is incompatible with NixOS's dynamic linking model. You can build velvet normally with `v run build.vsh release` — no special flags are needed. If you are packaging velvet as a Nix derivation, use the standard `nix build` workflow; velvet will detect the derivation sandbox automatically.

**On Windows, use GCC.** TCC can run into issues with some generated C code.

Update V to the latest version first:

```sh
v up
```

Build a release binary (recommended):

```sh
v run build.vsh release
```

Build a debug binary (faster to compile, slower to run):

```sh
v run build.vsh debug
```

The compiled binary is placed in `./bin/velvet` (or `./bin/velvet.exe` on Windows).

---

## Installation

Copy the binary to a directory on your `PATH`:

```sh
# Linux / macOS
cp bin/velvet ~/.local/bin/velvet

# Windows (PowerShell — run from the velvet directory)
Copy-Item .\bin\velvet.exe "$env:USERPROFILE\.config\velvet\bin\velvet.exe"
# Add that directory to your PATH if it isn't already
```

Verify the installation:

```sh
velvet --version
# velvet version 0.3.7
```

---

## Staying Up to Date

Pull the latest fixes and rebuild:

```sh
git pull
v run build.vsh release
# copy the new binary to PATH as above
```

To check whether you are on the latest release without rebuilding:

```sh
velvet check-updates
```

When up to date:

```txt
[INFO] Checking for velvet updates...
[INFO] Local version: 0.3.7
[INFO] Latest release: 0.3.7
[SUCCESS] velvet is up to date (0.3.7)
```

When behind:

```txt
[INFO] Checking for velvet updates...
[INFO] Local version: 0.3.6
[INFO] Latest release: 0.3.7
[UPDATE] velvet 0.3.7 is available (you have 0.3.6)

To update, run:
  cd velvet && git pull && v run build.vsh release
  then copy bin/velvet to your PATH
```

---

## Configuration

velvet is configured via a global or per-project TOML file.

**Global config** — applies to all projects:

```txt
~/.config/velvet/config.toml
```

**Per-project config** — create a `.velvet/config.toml` file at your project root with:

```sh
velvet init
```

If a config already exists, `velvet init` will **refuse to overwrite it** and print its current contents so you can review and edit it manually. To start fresh, delete `.velvet/config.toml` first.

Velvet looks for this path automatically. Key settings:

```toml
# Path to your V installation (set this if velvet can't find V automatically)
custom_vroot = "/path/to/v"

# Cache directory
custom_cache_dir = ".velvet/cache"

# Semantic tokens mode: "full", "syntax", or "none"
# "full"   — accurate resolve-based highlighting (default for files < 1000 lines)
# "syntax" — faster syntax-only pass, always used for large files
# "none"   — disable semantic tokens entirely
enable_semantic_tokens = "full"

[inlay_hints]
enable = true
enable_type_hints = true
enable_parameter_name_hints = true
enable_range_hints = true
enable_implicit_err_hints = true
enable_constant_type_hints = true
enable_enum_field_value_hints = true
enable_anon_fn_return_type_hints = true   # inferred return type on anonymous fn closing `}`

[code_lens]
enable = true
enable_run_lens = true
enable_inheritors_lens = true
enable_super_interfaces_lens = true
enable_run_tests_lens = true

[inspections]
# Warn on parameters never referenced in the function body.
# Parameters prefixed with `_` and test_* functions are excluded.
# Disabled by default. Set to true to enable.
enable_unused_parameter_warning = false
# Warn in real-time when a local variable is declared but never used.
# Enabled by default.
enable_unused_variable_warning = true
# Warn in real-time when an import is never referenced.
# Enabled by default.
enable_unused_import_warning = true
```

> **Editor override:** All of the above settings can also be supplied at runtime via the LSP `initializationOptions` field — no config file required. Editors like Zed send these automatically from `settings.json`. Values from `initializationOptions` take precedence over the TOML file.

---

## Editor Support

### Zed

Use the [V Enhanced](https://github.com/DaZhi-the-Revelator/zed-v-enhanced) extension. It is purpose-built for velvet and includes Zed-native syntax highlighting, snippets, folding, outline, and a Jupyter kernel for REPL execution.

Configure Zed's `settings.json` to point at the velvet binary:

```json
{
    "lsp": {
        "velvet": {
            "binary": {
                "path": "/path/to/velvet"
            }
        }
    }
}
```

### Neovim

velvet works with both **Neovim 0.11+** (native `vim.lsp` API) and older setups using **nvim-lspconfig**.

#### Neovim 0.11+ (native `vim.lsp.config`)

Neovim 0.11 introduced a built-in LSP configuration API that does not require nvim-lspconfig. Add the following to your `init.lua`:

```lua
-- Step 1: register the V filetype.
-- Neovim does not ship a built-in filetype for .v files (the extension is
-- ambiguous — Verilog also uses .v). Without this, vim.lsp.enable() silently
-- never attaches because no buffer ever receives the 'v' filetype.
vim.filetype.add({
  extension = {
    v   = 'v',
    vsh = 'v',
    vv  = 'v',
  },
})

-- Step 2: configure and enable velvet.
vim.lsp.config('velvet', {
  cmd = { vim.fn.expand('~/.local/bin/velvet'), '--stdio' },
  filetypes = { 'v', 'vsh', 'vv' },
  root_markers = { 'v.mod', '.git' },
})
vim.lsp.enable('velvet')
```

> **Important:** Always pass `--stdio` explicitly in `cmd`. Neovim's native LSP client starts the server process and pipes stdio without passing any command-line flags of its own — velvet defaults to stdio internally, but some environments require the flag to be explicit for the handshake to complete.
>
> **`root_markers` is a flat list**, not a nested table. Wrapping entries in an inner table (e.g. `{ { 'v.mod' }, '.git' }`) causes Neovim to treat each marker group as a conjunction — if your project has no `v.mod`, the group fails and the server never attaches. Use a flat list so velvet attaches in any V project, with or without a module file.
>
> **`vim.lsp.enable()` only attaches to buffers whose filetype matches.** `:checkhealth vim.lsp` reports "No active clients" if you run it without a V file open. Open a `.v` file first, then run `:checkhealth vim.lsp` — velvet should appear under **Active Clients**.

Verify the server is attached:

1. Open a `.v` file.
2. Run `:checkhealth vim.lsp` — velvet should appear under **Active Clients**.
3. Alternatively, run `:lua vim.print(vim.lsp.get_clients())` — you should see a table entry for velvet.

If velvet still does not appear, confirm the filetype was detected: run `:set ft?` while a `.v` file is open. It should print `filetype=v`. If it prints `filetype=verilog` or is blank, the `vim.filetype.add` block above is missing or loaded too late.

On Windows, expand the path to `velvet.exe`:

```lua
vim.filetype.add({
  extension = {
    v   = 'v',
    vsh = 'v',
    vv  = 'v',
  },
})

vim.lsp.config('velvet', {
  cmd = { vim.fn.expand('$USERPROFILE/.config/velvet/bin/velvet.exe'), '--stdio' },
  filetypes = { 'v', 'vsh', 'vv' },
  root_markers = { 'v.mod', '.git' },
})
vim.lsp.enable('velvet')
```

#### Older Neovim (nvim-lspconfig)

`nvim-lspconfig`'s built-in `v_analyzer` config hardcodes the binary name `v-analyzer`, so pointing it at `velvet` will silently fail — the server never attaches, and none of the default LSP keymaps (`gra`, `grr`, `grn`, `gri`, `grt`, `gO`) activate.

Instead, register velvet as a **new** server config before calling `setup`:

```lua
local lspconfig = require('lspconfig')
local configs = require('lspconfig.configs')

if not configs.velvet then
  configs.velvet = {
    default_config = {
      cmd = { vim.fn.expand('~/.local/bin/velvet'), '--stdio' },
      filetypes = { 'v', 'vsh', 'vv' },
      root_dir = lspconfig.util.root_pattern('v.mod', '.git'),
      single_file_support = true,
    },
  }
end

lspconfig.velvet.setup({})
```

On Windows, replace the `cmd` path with the actual location of `velvet.exe`, for example:

```lua
cmd = { vim.fn.expand('$USERPROFILE/.config/velvet/bin/velvet.exe'), '--stdio' },
```

Verify the server attached with `:checkhealth lsp` or `:LspInfo` — you should see `velvet` listed as attached to the current buffer. Once attached, all default Neovim LSP keymaps work without any additional configuration.

#### Code Lens in Neovim

velvet emits four types of Code Lens:

| Lens | Appears on | What it does |
|------|-----------|-------------|
| `▶ Run workspace` | `fn main()` | Runs the project root with `v run` |
| `single file` | `fn main()` | Runs only the current file with `v run` |
| `▶ Run test` / `all file tests` | `test_*` functions | Runs a single test or the entire test file |
| `N implementations` | `interface` declarations | Jumps to all structs that implement the interface |
| `implement N interfaces` | `struct` declarations | Jumps to all interfaces the struct satisfies |

Code Lens display requires the `vim.lsp.codelens` API, which is available in Neovim 0.9+. Add this to your `init.lua` to enable it:

```lua
-- Refresh and display code lenses when a V file is attached or saved.
vim.api.nvim_create_autocmd({ 'LspAttach', 'BufWritePost' }, {
  pattern = { '*.v', '*.vsh', '*.vv' },
  callback = function()
    vim.lsp.codelens.refresh()
  end,
})
```

To trigger a lens manually: place your cursor on the lens line and run `:lua vim.lsp.codelens.run()`.

The run lenses (`▶ Run workspace`, `single file`, `▶ Run test`) fire the custom commands `velvet.runWorkspace`, `velvet.runFile`, and `velvet.runTests`. Neovim does not handle these automatically — you need to register handlers for them. Add the following to your `init.lua`:

```lua
vim.lsp.commands['velvet.runWorkspace'] = function(cmd)
  local dir = vim.fn.fnamemodify(cmd.arguments[1], ':h')
  vim.cmd('split | terminal v run ' .. dir)
end

vim.lsp.commands['velvet.runFile'] = function(cmd)
  vim.cmd('split | terminal v run ' .. cmd.arguments[1])
end

vim.lsp.commands['velvet.runTests'] = function(cmd)
  local path = cmd.arguments[1]
  local name = cmd.arguments[2]
  if name then
    vim.cmd('split | terminal v test -run ' .. name .. ' ' .. path)
  else
    vim.cmd('split | terminal v test ' .. path)
  end
end
```

The `velvet.showReferences` command (used by the implementations and interfaces lenses) is handled natively by Neovim's LSP client — no extra configuration is needed for those lenses.

Any editor that supports the Language Server Protocol can use velvet by pointing its LSP client at the binary.

### CLion

velvet is used in CLion through the **LSP4IJ** plugin alongside the intellij-v plugin. The intellij-v plugin is a pure native plugin with no LSP client — it handles syntax highlighting via IntelliJ's lexer APIs. velvet handles all language intelligence via LSP. Both must be active at the same time.

The intellij-v plugin **must remain enabled** for syntax highlighting to work. JetBrains IDEs do not use LSP semantic tokens for base syntax coloring — they require a native lexer registered by a language plugin. velvet's semantic tokens are overlays that sit *on top* of the native highlighting; without the intellij-v plugin active, `.v` files render as plain un-styled text regardless of what velvet sends.

The consequence is that both are active for every `.v` file at once, and some features will be duplicated (completion items, inlay hints, diagnostics). There is currently no per-feature opt-out in LSP4IJ that would suppress only velvet's features where intellij-v already covers them. This is a known limitation of running a native language plugin alongside an LSP client in JetBrains IDEs.

Velvet suppresses LSP responses that would be actively misleading when used alongside the intellij-v plugin. Specifically, inlay hints, hover popups, and completion detail strings are omitted for any symbol whose type velvet cannot resolve — rather than showing the literal text `unknown`, velvet stays silent and lets the native plugin's annotation stand on its own.

**Disabling semantic token/inlay hint duplication** — if you notice function names, type names, or other identifiers highlighted twice (once by the intellij-v lexer and once by velvet's semantic tokens), you can disable velvet's semantic tokens entirely while keeping all other LSP features (hover, completion, go-to-definition, diagnostics, code lens, etc.) fully active. Add the following to your per-project `.velvet/config.toml` or to your global `~/.config/velvet/config.toml`:

```toml
enable_semantic_tokens = "none"
```

This causes velvet to return an empty token list for every semantic tokens request, so only the intellij-v plugin's native highlighting applies. Inlay hints is another area where duplication might occur. The following addition in the above mentioned `config.toml` will resolve that:

```toml
[inlay_hints]
enable = false
```

All other velvet features are unaffected.

> **Requires velvet ≥ 0.2.5 (rebuilt from source).** Older binaries had a bug where a `none` option return from the semantic tokens handler was incorrectly forwarded to LSP4IJ as an error response instead of an empty token list, causing LSP4IJ to ignore the setting and fall back to a previously cached result. The fix (returning `SemanticTokens{}` instead of an error when disabled) is present in the current source and takes effect after rebuilding.

#### Prerequisites

1. Keep the [intellij-v plugin](https://plugins.jetbrains.com/plugin/24183-vlang) **enabled** — it provides the lexer and syntax highlighting that CLion requires.
2. Install the [LSP4IJ plugin](https://plugins.jetbrains.com/plugin/23257-lsp4ij) from the JetBrains Marketplace and restart CLion.

#### Adding velvet via LSP4IJ

1. Open **Settings** → **Languages & Frameworks** → **Language Servers** (this entry is added by LSP4IJ).
2. Click **+** to add a new server.
3. Fill in the fields:

   | Field | Value |
   |---|---|
   | Name | `velvet` |
   | Server / Command | Path to the velvet binary (see below) |
   | Mappings / File name patterns | `*.v` |
   | Mappings / File type | press `+`, then choose **V** (or use file-name patterns only if the V file type isn’t registered) |

   **Linux / macOS:**

   ```txt
   /home/<you>/.local/bin/velvet
   ```

   **Windows:**

   ```txt
   C:\Users\<you>\.config\velvet\bin\velvet.exe
   ```

4. Leave the **Working directory** blank — CLion uses the project root automatically.
5. Click **OK** and restart CLion if prompted.

No `--stdio` flag is needed. velvet defaults to stdio transport internally.

#### Code Lens in CLion

CLion renders Code Lens annotations via the LSP4IJ plugin (required for built-in LSP support — see setup above). velvet emits four types of Code Lens:

| Lens | Appears on | What it does |
|------|-----------|-------------|
| `▶ Run workspace` | `fn main()` | Runs the project root with `v run` |
| `single file` | `fn main()` | Runs only the current file with `v run` |
| `▶ Run test` / `all file tests` | `test_*` functions | Runs a single test or the entire test file |
| `N implementations` | `interface` declarations | Jumps to all structs that implement the interface |
| `implement N interfaces` | `struct` declarations | Jumps to all interfaces the struct satisfies |

The implementations and interfaces lenses (`velvet.showReferences`) work out of the box — clicking them opens a references panel. The run lenses fire custom commands (`velvet.runWorkspace`, `velvet.runFile`, `velvet.runTests`) that must be mapped to CLion run configurations to do anything.

To wire the run lenses to CLion's terminal:

1. Open **Settings** → **Tools** → **LSP4IJ** → **Language Servers** → select **velvet** → **Configuration**.
2. Under **Client-side commands**, add a command mapping for each of the three run commands:

   | Command ID | Action |
   |---|---|
   | `velvet.runWorkspace` | Run `v run $FOLDER_PATH` in the terminal |
   | `velvet.runFile` | Run `v run $FILE_PATH` in the terminal |
   | `velvet.runTests` | Run `v test $FILE_PATH` in the terminal |

3. Click **OK**.

> **Note:** The exact UI for client-side command mappings depends on the LSP4IJ version. If the option is not available in your version, the run lenses will still appear in the gutter but clicking them will be a no-op. The implementations and interfaces lenses are unaffected and always work.

#### Verifying the connection

Open a V project in CLion and open any `.v` file. Check the status bar at the bottom of the editor window — an LSP indicator should appear. You can also open the **Event Log** (**View** → **Tool Windows** → **Event Log**) and look for a message confirming the language server started.

Test that features are working:

- **Hover** — hold the cursor over a function or struct name; a documentation popup should appear.
- **Completion** — type inside a function body and trigger completion with **Ctrl+Space**; velvet's suggestions should appear.
- **Go to Definition** — place the cursor on a symbol and press **Ctrl+B** (or **Ctrl+Click**); CLion should navigate to the declaration.
- **Diagnostics** — introduce a type error; a red underline and error tooltip should appear after a short delay.
- **Code Lens** — hover over `fn main()` or an `interface` declaration; lens annotations should appear above the line.

---

## CLI Commands

Beyond the LSP server itself, velvet ships several CLI sub-commands:

| Command | Description |
|---|---|
| `velvet init` | Create a `.velvet/config.toml` in the current project |
| `velvet doctor` | Print a structured environment report for bug reports |
| `velvet up` | Update velvet to the latest release |
| `velvet check-updates` | Check whether a newer release is available |
| `velvet clear-cache` | Delete the persistent stub index cache |

### `velvet doctor`

Runs a read-only diagnostic sweep and prints a structured report covering:

- **V toolchain** — absolute path to `v` on `PATH` and `v version` output.
- **Config file** — which config is active (local or global), its path, and its full contents.
- **Cache directory** — path and total size on disk.
- **Index file** — whether a stub index file exists inside the cache.
- **Log file** — path and size of the current log.

The output is designed to be pasted directly into a bug report. It replaces the old "check the log" troubleshooting instruction with a single structured snapshot.

---

## Troubleshooting

### Default keymaps produce nothing (grt, grr, grn, gO)

The Neovim default LSP keymaps (`grt` = type definition, `grr` = references, `grn` = rename, `gO` = document symbols, `gri` = implementation, `gra` = code action) only activate when velvet is **actually attached to the current buffer**. The server process appearing to start is not sufficient — it must complete the LSP handshake and attach.

Work through these steps in order:

#### Step 1 — Confirm attachment

Open a `.v` file, then run:

```vim
:lua vim.print(vim.lsp.get_clients({ bufnr = 0 }))
```

You should see a table with a `name = "velvet"` entry. If the table is empty, velvet is not attached to the buffer — the keymaps will never fire. Continue to the steps below to find out why.

#### Step 2 — Check the filetype

Run `:set ft?` while a `.v` file is open. It must print `filetype=v`.

- If it prints `filetype=verilog` or is blank, Neovim has not detected the V filetype. Add the `vim.filetype.add` block from the Neovim setup section to your `init.lua` and ensure it is loaded before `vim.lsp.enable('velvet')` or `lspconfig.velvet.setup({})` is called.
- `.v` is ambiguous — Verilog also uses it, and without explicit registration, Neovim may silently pick the wrong filetype or none at all.

#### Step 3 — nvim-lspconfig users: do not use `lspconfig.v_analyzer.setup()`

The built-in `v_analyzer` config hardcodes `cmd = { 'v-analyzer' }`. Using it for velvet means Neovim tries to launch the wrong binary (or nothing, if `v-analyzer` is not on your PATH). Velvet never starts, so the keymaps never work.

Register velvet as a **new** config using `configs.velvet = { ... }` as shown in the [nvim-lspconfig section](#older-neovim-nvim-lspconfig) above. Do not call `lspconfig.v_analyzer.setup({})` alongside it.

#### Step 4 — Verify `--stdio` is in `cmd`

Ensure your `cmd` table includes `'--stdio'` as the second element:

```lua
cmd = { '/path/to/velvet', '--stdio' },
```

Without `--stdio`, the handshake may fail silently on some systems, leaving the server running but unattached.

#### Step 5 — Check root detection

Velvet must find a root marker to attach. Run:

```vim
:lua vim.print(vim.lsp.get_clients({ bufnr = 0 })[1].root_dir)
```

It should print your project root. If it prints `nil`, velvet could not find a root marker.

- Ensure `root_markers = { 'v.mod', '.git' }` is a **flat list**, not a nested table. Using `{ { 'v.mod' }, '.git' }` treats each inner table as a conjunction — if `v.mod` is absent, that group fails entirely.
- If your project has neither a `v.mod` nor a `.git`, add `single_file_support = true` (nvim-lspconfig) or open the file from within a directory that has one.

#### Step 6 — Check `:checkhealth vim.lsp`

Run `:checkhealth vim.lsp` **with a `.v` file open**. If you run it without a V buffer active, it will report no clients — that is expected. With a V file open, velvet should appear under **Active Clients**. Any warnings or errors reported by checkhealth will point at the remaining misconfiguration.

---

## Relationship to Upstream

Velvet diverges from [vlang/v-analyzer](https://github.com/vlang/v-analyzer) with bug fixes, feature additions, and architectural improvements that have not been merged upstream. The core `jsonrpc` and `lsp` protocol modules are unchanged. Velvet is editor-agnostic — Zed, Neovim, and CLion are all supported as equal clients. Editor-specific integration lives in separate repositories; see [Editor Support](#editor-support) above.

---

## Authors

- Maintained by [DaZhi-the-Revelator](https://github.com/DaZhi-the-Revelator)
- Original v-analyzer by [VOSCA](https://github.com/vlang/vls/tree/old_vls), based on [VLS](https://github.com/vlang/vls)

---

## License

MIT — see [LICENSE](LICENSE).
