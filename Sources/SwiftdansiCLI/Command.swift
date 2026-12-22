import ArgumentParser
import Foundation
import Swiftdansi
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct SwiftdansiCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "swiftdansi",
        abstract: "Markdown to ANSI renderer.",
        version: "0.3.3")

    @Option(help: "Input file (default: stdin). Use - for stdin explicitly.")
    public var `in`: String?

    @Option(help: "Output file (default: stdout)")
    public var out: String?

    @Option(help: "Wrap width (default: TTY cols or 80)")
    public var width: Int?

    @Flag(help: "Disable hard wrapping")
    public var noWrap: Bool = false

    @Flag(help: "Disable ANSI/OSC output")
    public var noColor: Bool = false

    @Flag(help: "Disable OSC-8 hyperlinks")
    public var noLinks: Bool = false

    @Flag(help: "Force-enable OSC-8 hyperlinks (overrides auto-detect)")
    public var forceLinks: Bool = false

    @Option(help: "Theme (default|dim|bright|solarized|monochrome|contrast)")
    public var theme: ThemeName?

    @Option(help: "Spaces per list nesting level (default: 2)")
    public var listIndent: Int?

    @Option(help: "Prefix for blockquotes (default: \"│ \" )")
    public var quotePrefix: String?

    @Option(help: "Table border style: unicode|ascii|none")
    public var tableBorder: TableBorder?

    @Option(help: "Spaces around table cell content")
    public var tablePadding: Int?

    @Flag(help: "Reduce separator rows in tables")
    public var tableDense: Bool = false

    @Option(help: "Table truncation toggle (true/false)")
    public var tableTruncate: Bool?

    @Flag(help: "Disable table cell truncation")
    public var noTableTruncate: Bool = false

    @Option(help: "Table ellipsis marker")
    public var tableEllipsis: String?

    @Option(help: "Code wrap toggle (true/false)")
    public var codeWrap: Bool?

    @Flag(help: "Disable code line wrapping")
    public var noCodeWrap: Bool = false

    @Option(help: "Code box toggle (true/false)")
    public var codeBox: Bool?

    @Flag(help: "Disable code box drawing")
    public var noCodeBox: Bool = false

    @Flag(help: "Enable code line-number gutter")
    public var codeGutter: Bool = false

    public init() {}

    public func validate() throws {
        for (flag, path) in [("--in", self.in), ("--out", self.out)] {
            if let path, path.allSatisfy(\.isWhitespace) {
                throw ValidationError("\(flag) requires a nonblank file path.")
            }
        }
    }

    var renderOptions: RenderOptions {
        RenderOptions(
            wrap: !self.noWrap,
            width: self.width,
            hyperlinks: self.forceLinks ? true : self.noLinks ? false : nil,
            color: self.noColor || self.out != nil ? false : nil,
            theme: self.theme,
            listIndent: self.listIndent,
            quotePrefix: self.quotePrefix,
            tableBorder: self.tableBorder,
            tablePadding: self.tablePadding,
            tableDense: self.tableDense,
            tableTruncate: self.tableTruncate ?? !self.noTableTruncate,
            tableEllipsis: self.tableEllipsis,
            codeBox: self.codeBox ?? !self.noCodeBox,
            codeGutter: self.codeGutter,
            codeWrap: self.codeWrap ?? !self.noCodeWrap)
    }

    public func run() throws {
        signal(SIGPIPE, SIG_IGN)

        let inputData: Data = if let path = `in`, path != "-" {
            try Data(contentsOf: URL(fileURLWithPath: path))
        } else {
            FileHandle.standardInput.readDataToEndOfFile()
        }

        guard let markdown = String(data: inputData, encoding: .utf8) else {
            throw ValidationError("Input is not valid UTF-8")
        }

        let output = Swiftdansi.render(markdown, options: self.renderOptions)

        if let outPath = out {
            try output.write(to: URL(fileURLWithPath: outPath), atomically: true, encoding: .utf8)
        } else {
            do {
                try FileHandle.standardOutput.write(contentsOf: Data(output.utf8))
            } catch {
                guard isBrokenPipe(error) else {
                    throw error
                }
            }
        }
    }
}

private func isBrokenPipe(_ error: Error) -> Bool {
    let error = error as NSError
    if error.domain == NSPOSIXErrorDomain, error.code == Int(EPIPE) {
        return true
    }
    guard let underlyingError = error.userInfo[NSUnderlyingErrorKey] as? NSError else {
        return false
    }
    return underlyingError.domain == NSPOSIXErrorDomain && underlyingError.code == Int(EPIPE)
}
