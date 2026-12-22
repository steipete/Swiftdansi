import Testing
@testable import Swiftdansi

struct LayoutBoundaryTests {
    @Test
    func `wrapped code ignores control width`() {
        let colored = "\u{001B}[31mabcd1234\u{001B}[0m"
        let code = "```\n\(colored)\n```"
        #expect(strip(code, options: RenderOptions(width: 4)) == "abcd\n1234\n\n")
        let highlighted = render(code, options: RenderOptions(width: 4, color: true, highlighter: { line, _ in line }))
        #expect(highlighted == "\u{001B}[31mabcd\n1234\u{001B}[0m\n\n")
        #expect(strip("```\n界a\n```", options: RenderOptions(width: 1)) == "界\na\n\n")
    }

    @Test
    func `negative layout dimensions`() {
        let options = RenderOptions(width: .min, listIndent: .min, tablePadding: -1)
        let resolved = resolve(options)
        #expect(resolved.width == 0)
        #expect(resolved.listIndent == 0)
        #expect(resolved.tablePadding == 0)
        let terminal = TerminalContext(environment: [:], isTTY: false, width: -1)
        #expect(resolve(RenderOptions(), terminal: terminal).width == 80)
    }

    @Test
    func `orphan phrases do not overflow blockquote content width`() {
        let out = strip(
            "> go with a kitten",
            options: RenderOptions(width: 12, color: false))
        #expect(out.split(separator: "\n").allSatisfy { visibleWidth(String($0)) <= 12 })
        #expect(out.contains("kitten"))
    }

    @Test(arguments: ["", "# ", "- ", "> ", "| A |\n| --- |\n| "])
    func `text without spaces stays within width`(prefix: String) {
        let text = "日本語の説明を省略しない表示にする"
        let out = strip(prefix + text, options: RenderOptions(width: 12, tableTruncate: false))
        #expect(out.split(separator: "\n").allSatisfy { visibleWidth(String($0)) <= 12 })
        #expect(out.filter(\.isLetter).contains(text))
    }

    @Test
    func `last fragment of an overlong word can share a line`() {
        #expect(wrapText("abcdefghijk next", width: 10, wrap: true) == ["abcdefghij", "k next"])
        #expect(wrapText("x abcdefghijk next", width: 10, wrap: true) == ["x", "abcdefghij", "k next"])
        #expect(wrapText("abcdefghijk next", width: 10, wrap: false) == ["abcdefghijk next"])
    }

    @Test
    func `splitting styled text keeps controls before combining marks intact`() {
        let out = render("> `abc`\u{0301}defgh", options: RenderOptions(width: 6, color: true))
        #expect(stripANSI(out) == "│ abc\u{0301}d\n│ efgh\n")
    }

    @Test
    func `list code preserves indentation and nested text alignment`() {
        let code = "- example\n\n  ```python\n  if ready:\n      run()\n  ```"
        let out = strip(code, options: RenderOptions(wrap: false, color: false, codeBox: false))
        #expect(out.contains("  if ready:\n      run()"))
        let nested = strip(
            "- outer\n  - alpha bravo charlie delta echo foxtrot golf",
            options: RenderOptions(width: 20, color: false))
        let continuation = nested.split(separator: "\n").first { $0.contains("charlie") } ?? ""
        #expect(continuation.hasPrefix("    "))
        let indented = strip(
            "- outer\n  - inner",
            options: RenderOptions(wrap: false, color: false, listIndent: 4))
        #expect(indented.contains("\n    - inner"))
    }

    @Test(arguments: [false, true], [false, true])
    func `list code reserves prefix width`(box: Bool, gutter: Bool) {
        let code = "- example\n\n  ```\n  " + String(repeating: "x", count: 40) + "\n  second\n  ```"
        let out = strip(code, options: RenderOptions(width: 20, color: false, codeBox: box, codeGutter: gutter))
        #expect(out.split(separator: "\n").allSatisfy { visibleWidth(String($0)) <= 20 })
    }

    @Test
    func `short table cells close raw hyperlinks before their neighbor`() throws {
        let open = "\u{001B}]8;;https://example.test\u{0007}"
        let close = "\u{001B}]8;;\u{0007}"
        let out = render(
            "| A | B |\n| --- | --- |\n| \(open)short | next |",
            options: RenderOptions(width: 80, hyperlinks: true, color: true, tableTruncate: false))
        let line = try #require(out.split(separator: "\n").first { $0.contains("next") })
        let end = try #require(line.range(of: close))
        let neighbor = try #require(line.range(of: "next"))
        #expect(end.upperBound <= neighbor.lowerBound)
    }
}

struct ContinuationBoundaryTests {
    @Test
    func `selective resets do not accumulate carried ANSI history`() {
        let red = "\u{001B}[31m"
        let markdown = Array(repeating: "> \(red)red\u{001B}[39m  ", count: 100).joined(separator: "\n")
        let out = render(markdown, options: RenderOptions(wrap: false, color: true))
        #expect(out.components(separatedBy: red).count == 101)
        #expect(out.utf8.count < 10000)
    }

    @Test
    func `partial style resets retain only the active attributes`() throws {
        let out = render(
            "> \u{001B}[1m\u{001B}[38;2;255;0;0mfirst\u{001B}[22m  \n> second\u{001B}[39m",
            options: RenderOptions(wrap: false, color: true))
        let second = try #require(out.split(separator: "\n").first { $0.contains("second") })
        #expect(second.contains("\u{001B}[38;2;255;0;0m"))
        #expect(!second.contains("\u{001B}[1m"))
    }

    @Test(arguments: ["", "diff"])
    func `list blockquotes preserve code wrapping decisions`(language: String) {
        let markdown = "- example\n\n  > ```\(language)\n  > echo hello world!\n  > ```"
        let out = strip(markdown, options: RenderOptions(
            width: 20, color: false, codeBox: false, codeWrap: language == "diff"))
        #expect(out.contains("echo hello world!"))
    }
}

struct HeadingAndLinkBoundaryTests {
    @Test(arguments: ["# alpha bravo charlie", "> # alpha bravo charlie"])
    func `headings obey the content width`(markdown: String) {
        let out = strip(markdown, options: RenderOptions(width: 12, color: false))
        #expect(out.split(separator: "\n").allSatisfy { visibleWidth(String($0)) <= 12 })
        #expect(out.contains("charlie"))
    }

    @Test
    func `long link destinations have a bounded continuation cost`() {
        let url = "https://example.test/" + String(repeating: "x", count: 8192)
        let label = Array(repeating: "word", count: 1000).joined(separator: " ")
        let out = render(
            "> [\(label)](\(url))",
            options: RenderOptions(width: 10, hyperlinks: true, color: true))
        #expect(out.utf8.count < 100_000)
        #expect(stripANSI(out).components(separatedBy: "word").count == 1001)
    }
}

struct SGRReplayBoundaryTests {
    @Test(arguments: ["1;2;22", "5;6;25", "11;10", "52;54", "64;65", "74;75", "48;5;42;49"])
    func `reset attribute groups`(_ parameters: String) throws {
        let out = render(
            "> \u{001B}[\(parameters)mfirst  \n> second",
            options: RenderOptions(wrap: false, color: true, quotePrefix: ""))
        let continuation = try #require(out.split(separator: "\n").last)
        #expect(continuation.hasSuffix("\u{001B}[0msecond"))
    }

    @Test(arguments: ["38:2::255:0:0", "38:2:255:0:0", "38:5:196", "4:3"])
    func `supported subparameters continue across lines`(parameters: String) throws {
        let control = "\u{001B}[\(parameters)m"
        let out = render(
            "> \(control)first  \n> second\u{001B}[0m",
            options: RenderOptions(wrap: false, color: true))
        let second = try #require(out.split(separator: "\n").first { $0.contains("second") })
        #expect(second.contains(control))
    }

    @Test
    func `oversized SGR subparameters are not replayed`() {
        let control = "\u{001B}[4" + String(repeating: ":0", count: 4096) + "m"
        let markdown = "> \(control)word  \n" + Array(repeating: "> word  ", count: 99).joined(separator: "\n")
        let out = render(markdown, options: RenderOptions(wrap: false, color: true))
        #expect(out.utf8.count < 20000)
        #expect(stripANSI(out).components(separatedBy: "word").count == 101)
    }
}
