# Swiftdansi Demo CLI

Minimal macOS CLI that exercises the Swiftdansi library with Swift 6.2.

## Run
From this folder:

```
swift run SwiftdansiDemo --theme bright --width 48
```

Omit the path for the built-in sample. An explicit path must contain a non-whitespace character. To render a Markdown file, run

```
swift run SwiftdansiDemo --plain ../../README.md
```

Options:

```
--theme <default|dim|bright|solarized|monochrome|contrast>
--width <n>
--plain
```
