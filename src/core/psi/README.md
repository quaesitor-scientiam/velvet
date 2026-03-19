## Description

`psi` module describes Program Structure Interface (PSI) for V language.

## Notes

### Line cache in `PsiFile`

`PsiFile` caches the result of `source_text.split_into_lines()` in the `source_lines` field.
Access it via `get_lines()` instead of calling `source_text.split_into_lines()` directly.
The cache is built lazily on first use and invalidated automatically on `reparse()`.

This matters because `text_range()` on `PsiElementImpl` is called for every PSI element
during indexing (potentially hundreds of thousands of times per file). Splitting the
entire source on each call was the root cause of 10+ minute indexing times when
UTF-16 column conversion was added.
