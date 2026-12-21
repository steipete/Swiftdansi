import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

struct TerminalContext {
    let environment: [String: String]
    let isTTY: Bool
    let width: Int?

    static func current(stream: FileHandle = .standardOutput) -> TerminalContext {
        let environment = ProcessInfo.processInfo.environment
        let fileDescriptor = stream.fileDescriptor
        return TerminalContext(
            environment: environment,
            isTTY: isatty(fileDescriptor) != 0,
            width: terminalWidth(
                environment: environment,
                detectedWidth: detectedTerminalWidth(fileDescriptor: fileDescriptor)))
    }
}

struct ResolvedOptions {
    var wrap: Bool
    var width: Int?
    var color: Bool
    var hyperlinks: Bool
    var theme: Theme
    var highlighter: Highlighter?
    var listIndent: Int
    var listMarker: String
    var quotePrefix: String
    var tableBorder: TableBorder
    var tablePadding: Int
    var tableDense: Bool
    var tableTruncate: Bool
    var tableEllipsis: String
    var codeBox: Bool
    var codeGutter: Bool
    var codeWrap: Bool
}

func resolve(_ user: RenderOptions, terminal: TerminalContext = .current()) -> ResolvedOptions {
    let wrap = user.wrap ?? true
    let terminalWidth = terminal.width.flatMap { $0 > 0 ? $0 : nil } ?? 80
    let width = user.width.map { max(0, $0) } ?? (wrap ? terminalWidth : nil)
    let color = user.color ?? terminal.isTTY
    let hyperlinks = color ? (user.hyperlinks ?? hyperlinkSupported(
        environment: terminal.environment,
        isTTY: terminal.isTTY)) : false
    return ResolvedOptions(
        wrap: wrap,
        width: width,
        color: color,
        hyperlinks: hyperlinks,
        theme: user.customTheme ?? Themes.named(user.theme ?? .default),
        highlighter: user.highlighter,
        listIndent: max(0, user.listIndent ?? 2),
        listMarker: user.listMarker ?? "-",
        quotePrefix: user.quotePrefix ?? "│ ",
        tableBorder: user.tableBorder ?? .unicode,
        tablePadding: max(0, user.tablePadding ?? 1),
        tableDense: user.tableDense ?? false,
        tableTruncate: user.tableTruncate ?? true,
        tableEllipsis: user.tableEllipsis ?? "…",
        codeBox: user.codeBox ?? true,
        codeGutter: user.codeGutter ?? false,
        codeWrap: user.codeWrap ?? true)
}

func terminalWidth(environment: [String: String], detectedWidth: Int?) -> Int? {
    if let detectedWidth {
        return detectedWidth
    }
    if let columns = environment["COLUMNS"], let value = Int(columns) {
        return value
    }
    return nil
}

func detectedTerminalWidth(fileDescriptor: Int32 = STDOUT_FILENO) -> Int? {
    var terminalSize = winsize()
    #if canImport(Darwin)
    let result = ioctl(fileDescriptor, TIOCGWINSZ, &terminalSize)
    #elseif canImport(Glibc)
    let result = ioctl(fileDescriptor, UInt(TIOCGWINSZ), &terminalSize)
    #endif
    #if canImport(Darwin) || canImport(Glibc)
    if result == 0, terminalSize.ws_col > 0 {
        return Int(terminalSize.ws_col)
    }
    #endif
    return nil
}
