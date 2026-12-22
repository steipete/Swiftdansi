# Swiftdansi – Design Spec

Goal: Swift 6.2 Markdown → ANSI renderer and CLI, mirroring Markdansi behavior with no runtime dependencies beyond `swift-markdown` and accurate width handling via `swift-displaywidth`.

## Core Dependencies
- `swift-markdown` for GFM-compatible parsing (tables, task lists, strikethrough, autolink literals).
- `swift-displaywidth` for grapheme/emoji-aware width calculations.
- `swift-argument-parser` for the CLI.

## Surface Area
### Library
- `render(_ markdown: String, options: RenderOptions = .init()) -> String`
- `createRenderer(options:) -> (String) -> String`
- `strip(_ markdown: String, options:) -> String` (forces `color=false` and `hyperlinks=false`; preserves an explicit wrap choice and otherwise enables wrapping).

`RenderOptions` fields match Markdansi:
- `wrap` (default `true`), `width` (default TTY cols or 80 when wrapping).
- `hyperlinks` (default: auto when color enabled), `color` (default: TTY).
- `theme` / `customTheme`, built-ins: `default | dim | bright | solarized | monochrome | contrast`.
- `listIndent` (default 2), `listMarker` (default `-`), `quotePrefix` (default `│ `).
- Table: `tableBorder unicode|ascii|none`, `tablePadding`, `tableDense`, `tableTruncate`, `tableEllipsis`.
- Code: `codeBox`, `codeGutter`, `codeWrap`.
- `highlighter` closure `(code, lang?) -> String` applied to fenced code lines.

### CLI
`swiftdansi [--in FILE] [--out FILE] [--width N] [--no-wrap] [--no-color] [--no-links] [--force-links] [--theme ...] [--list-indent N] [--quote-prefix STR] [--table-border ascii|unicode|none] [--table-padding N] [--table-dense] [--table-truncate BOOL] [--no-table-truncate] [--table-ellipsis STR] [--code-wrap BOOL] [--no-code-wrap] [--code-box BOOL] [--no-code-box] [--code-gutter]`
- `--version` prints the release version and exits.
- Explicit input and output paths must contain a non-whitespace character. Spaces in filenames are preserved.
- Input: stdin when `--in` missing or `-`.
- Output: stdout unless `--out` provided.
- Handles SIGPIPE for filter-style use.

## Behavior & Rules
- Shows image alt text and DocC symbol names, ignores inline HTML and displays only the label for `mailto:` links.
- Negative widths, list indentation and table padding are treated as zero. Automatic width falls back to 80 columns if terminal detection and `COLUMNS` supply no positive value.
- Hyperlinks: OSC‑8 when enabled and color is on; otherwise falls back to underlined label plus `(url)` suffix.
- Wrapping: word-wrap on spaces using display width. Split overlong words at grapheme boundaries, keeping ANSI sequences intact. A single grapheme wider than the available space occupies its own line. Soft breaks collapse to spaces (indent trimmed) unless adjacent to definitions; preserves hard breaks; width ignored when `wrap=false`. Wrap tries to avoid orphaned trailing articles/prepositions when possible.
- Code blocks can include a language label and line numbers. Single-line blocks omit the box. With wrapping and `codeWrap` enabled, non-diff code wraps by display width. ANSI controls stay intact and a wide character can occupy a line on its own.
- Tables: unicode/ascii/none borders, padding, alignment from GFM markers, optional truncation with ellipsis; width balancing shrinks widest columns until fit.
- Lists: supports ordered/unordered and task checkboxes; tight rendering by default. Wrapping reserves the full visible marker width, and nested code blocks retain their own wrapping rules.
- Blockquotes: wraps with styled prefix (`│ `).
- Wrapped table cells and blockquotes close ANSI styles and links before borders or prefixes, then reopen them on the continuation. Hyperlink reopening is limited to 64 KiB of replay per block or cell; remaining text stays visible without a repeated link once that budget is exhausted.
- Nested inline spans restore the surrounding style after their reset. Truncated table cells close active colors before the ellipsis, including truecolor channels set to zero.
- Thematic breaks: 40-character em-dash line, clamped by width when wrapping.

## Platforms & Toolchain
- Platforms: macOS 14+, iOS 17+, tvOS 17+, watchOS 10+, visionOS 1+, and Ubuntu 24.04.
- Swift 6.2 language mode. Build/test with SwiftPM + Swift Testing.

## Testing
- Swift Testing suite covering inline formatting, wrapping, hyperlinks on/off, code boxes, and table rendering; more cases can be added mirroring Markdansi vitest fixtures.

## Non-goals (v1)
- Syntax highlighting bundle (only hook provided).
- Image/HTML passthrough, math, footnotes.
