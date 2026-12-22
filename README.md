# Swiftdansi

[![CI](https://img.shields.io/github/actions/workflow/status/steipete/Swiftdansi/ci.yml?branch=main&style=flat-square&label=ci)](https://github.com/steipete/Swiftdansi/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/steipete/Swiftdansi?style=flat-square)](https://github.com/steipete/Swiftdansi/releases/latest)
[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org)
[![Platforms](https://img.shields.io/badge/platforms-Apple%20%7C%20Linux-555?style=flat-square)](#platforms)
[![License](https://img.shields.io/github/license/steipete/Swiftdansi?style=flat-square)](LICENSE)

<p align="center">
  <img src="./swiftdansi.png" alt="Swiftdansi README header" width="1100">
</p>

Swiftdansi renders Markdown as ANSI-styled terminal output from Swift or the command line.

## Install

Add Swiftdansi to your Swift package dependencies:

```swift
dependencies: [
    .package(url: "https://github.com/steipete/Swiftdansi.git", from: "0.4.0"),
]
```

Then add the library product to your target:

```swift
dependencies: [
    .product(name: "Swiftdansi", package: "Swiftdansi"),
]
```

## Quick start

```swift
import Swiftdansi

let markdown = "# Hello\n\nRender **Markdown** in your terminal."
let output = render(markdown, options: RenderOptions(width: 48))
print(output)
```

`render` detects terminal color, hyperlink support, and width unless you override them. Use `createRenderer(options:)` to reuse resolved options, or `strip(_:options:)` for plain text without ANSI or OSC sequences.

## Rendering controls

`RenderOptions` groups the renderer's behavior without changing the input Markdown:

| Area | Controls |
| --- | --- |
| Layout | wrapping, output width, list indentation, and quote prefixes |
| Tables | border style, padding, density, truncation, and ellipsis |
| Code | boxes, line-number gutters, wrapping, and a custom highlighter |
| Appearance | six built-in themes, custom themes, color, and OSC 8 hyperlinks |

See the [behavior and option reference](docs/spec.md) for the full rendering contract and the [DocC catalog](Sources/Swiftdansi/Swiftdansi.docc/Swiftdansi.md) for the public API.

## CLI

The package includes the `swiftdansi` executable. From a source checkout:

```sh
printf '# Hello **terminal**\n' | swift run swiftdansi --no-color
```

Use `--in` and `--out` for files. Both require a nonblank path. Omit them for standard input and output. File output is plain text.

Run `swift run swiftdansi --version` for the version or `swift run swiftdansi --help` for the complete flag list. The [demo package](Examples/SwiftdansiCLI) shows a separate executable consuming the library.

## Platforms

The package requires Swift 6.2. `Package.swift` declares macOS 14, iOS 17, tvOS 17, watchOS 10, and visionOS 1; CI also builds and tests the library and CLI on Linux.

## Credits

Swiftdansi is a Swift port of [Markdansi](https://github.com/steipete/Markdansi), the original TypeScript implementation.

## Development

macOS CI and release verification use the default Xcode 27 toolchain on the Apple silicon `xcode-27` runner while preserving the macOS 14 deployment target. Linux keeps its separate development-container toolchain.

```sh
swift build
swift test
```

The repository also includes a VS Code development container with a pinned Swift toolchain for Linux development.

## License

[MIT](LICENSE)
